"use strict";
const path = require("node:path");
const fs = require("node:fs");
const {
  app,
  BrowserWindow,
  dialog,
  ipcMain,
  Menu,
  safeStorage,
  nativeTheme,
} = require("electron");
const { Store } = require("./store.cjs");
const { Files } = require("./files.cjs");
const { Coordinator } = require("./coordinator.cjs");
const { bindShell, isolate, protect, from } = require("./shell.cjs");
const { validate, listModels, generate, presets } = require("./models.cjs");

const assets = app.isPackaged
  ? process.resourcesPath
  : path.resolve(__dirname, "../build/desktop");
const dir = path.join(assets, "ui");
const helper = path.join(assets, "OnDevice");
app.setName("Open Bot");
process.umask(0o077);
process.env.SAND_DISABLE_TELEMETRY = "1";
process.env.SAND_DISABLE_ANALYTICS = "1";

async function launch({
  profile = path.join(app.getPath("appData"), "Open Bot Desktop"),
  hidden = false,
  trace,
  infer,
} = {}) {
  fs.mkdirSync(profile, { recursive: true, mode: 0o700 });
  app.setPath("userData", profile);
  if (!app.requestSingleInstanceLock()) {
    app.quit();
    return;
  }
  await app.whenReady();
  if (!fs.existsSync(path.join(dir, "index.html")))
    throw Error("Run npm run desktop:prepare before starting Open Bot.");
  const store = new Store(path.join(profile, "workspace.sqlite"), safeStorage);
  const files = new Files(path.join(profile, "files"));
  const web = {
    sandbox: true,
    contextIsolation: true,
    nodeIntegration: false,
    webSecurity: true,
    webviewTag: false,
    allowRunningInsecureContent: false,
    spellcheck: true,
  };
  const win = new BrowserWindow({
    show: false,
    width: 1200,
    height: 820,
    minWidth: 760,
    minHeight: 530,
    title: "Open Bot",
    titleBarStyle: "hiddenInset",
    trafficLightPosition: { x: 19, y: 22 },
    backgroundColor: nativeTheme.shouldUseDarkColors ? "#191919" : "#fafafa",
    webPreferences: {
      ...web,
      preload: path.join(dir, "preload.cjs"),
      partition: "persist:workspace",
      backgroundThrottling: !hidden,
    },
  });
  const wc = win.webContents;
  protect(win);
  isolate(wc.session, dir);
  let panel,
    quitting = false;
  const send = (channel, value) => {
    if (!quitting && !wc.isDestroyed()) wc.send(channel, value);
  };
  const toast = (text) => send("openbot:toast", text);
  function state() {
    const id = store.get("selected");
    const bot = id ? store.bot(id) : null;
    const models = store.models();
    const modelId = store.modelId(id);
    return {
      bot: bot?.name,
      group: !!bot?.isGroup,
      selected: id,
      defaultId: store.modelId(),
      override: id ? store.get("model:" + id) : null,
      models,
      modelId,
      model: bot?.isGroup
        ? "Group models"
        : models.find((m) => m.id === modelId)?.name,
      busy: c.active.has(id),
    };
  }
  function refresh() {
    if (quitting) return;
    const s = state();
    send("openbot:state", { model: s.model, busy: s.busy });
    if (panel && !panel.isDestroyed())
      panel.webContents.send("models:state", s);
  }
  const c = new Coordinator(store, {
    helper,
    attachments: files,
    infer,
    notify: (event, value) => (event === "error" ? toast(value) : refresh()),
  });
  if (trace) {
    const call = c.call.bind(c);
    c.call = (method, a) => {
      trace(method, a);
      return call(method, a);
    };
  }
  function settings() {
    if (panel && !panel.isDestroyed()) {
      panel.show();
      return;
    }
    const root = path.join(__dirname, "settings");
    panel = new BrowserWindow({
      parent: win,
      show: false,
      width: 800,
      height: 630,
      minWidth: 720,
      minHeight: 550,
      titleBarStyle: "hiddenInset",
      trafficLightPosition: { x: 18, y: 20 },
      backgroundColor: nativeTheme.shouldUseDarkColors ? "#1b1b1b" : "#fff",
      title: "Models",
      webPreferences: {
        ...web,
        partition: "model-settings",
        preload: path.join(root, "preload.cjs"),
      },
    });
    protect(panel);
    isolate(panel.webContents.session, root);
    panel.on("closed", () => {
      panel = null;
    });
    panel.once("ready-to-show", () => {
      if (!hidden) panel?.show();
    });
    panel.loadFile(path.join(root, "index.html"));
  }
  function pick(bot, id) {
    store.choose(bot, id);
    refresh();
  }
  function menu() {
    const s = state();
    const template = [];
    if (s.bot && !s.group) {
      template.push(
        { label: "For " + s.bot, enabled: false },
        {
          label: "Use workspace default",
          type: "radio",
          checked: !s.override,
          click: () => pick(s.selected, null),
        },
      );
      for (const m of s.models)
        template.push({
          label: m.name,
          type: "radio",
          checked: m.id === s.override,
          click: () => pick(s.selected, m.id),
        });
      template.push({ type: "separator" });
    }
    template.push(
      {
        label: "Workspace default",
        submenu: s.models.map((m) => ({
          type: "radio",
          label: m.name,
          checked: m.id === s.defaultId,
          click: () => pick(null, m.id),
        })),
      },
      { label: "Connect or manage models…", click: settings },
    );
    Menu.buildFromTemplate(template).popup({ window: win });
  }
  ipcMain.handle("models:request", async (e, action, input) => {
    if (!from(panel, e)) return { error: "Unexpected window." };
    try {
      if (action === "load") return { state: state(), presets };
      if (action === "save") {
        const id = store.saveModel(input);
        if (input.scope !== "none")
          pick(input.scope === "bot" ? input.botId : null, id);
        refresh();
        return { state: state(), id };
      }
      if (action === "delete") {
        store.removeModel(input.id);
        refresh();
        return { state: state() };
      }
      if (action === "pick") {
        pick(input.botId, input.id);
        return { state: state() };
      }
      if (action === "list" || action === "test") {
        const config = validate(input, action === "list");
        config.key = store.secret(input, config);
        if (action === "list") return { ids: await listModels(config) };
        await generate(config, {
          helper,
          instructions: "Answer concisely.",
          messages: [{ role: "user", content: "Reply with OK." }],
          signal: AbortSignal.timeout(45000),
          onText() {},
        });
        return { ok: true };
      }
      throw Error("Unsupported operation.");
    } catch (error) {
      return { error: error.message };
    }
  });
  const stop = () => c.stop(store.get("selected"));
  for (const [name, fn] of Object.entries({
    menu,
    stop,
    ready: refresh,
    settings,
  }))
    ipcMain.on("openbot:" + name, (e) => {
      if (from(win, e)) fn();
    });
  bindShell({ win, dir, coordinator: c, store, files, toast, settings, trace });
  const newBot = () => {
    c.create({ name: "New Bot" });
    wc.reload();
  };
  Menu.setApplicationMenu(
    Menu.buildFromTemplate([
      {
        label: "Open Bot",
        submenu: [
          { role: "about" },
          { type: "separator" },
          { label: "Models…", accelerator: "CmdOrCtrl+,", click: settings },
          { type: "separator" },
          { role: "hide" },
          { role: "hideOthers" },
          { role: "unhide" },
          { type: "separator" },
          { role: "quit" },
        ],
      },
      {
        label: "File",
        submenu: [
          { label: "New Bot", accelerator: "CmdOrCtrl+N", click: newBot },
          {
            label: "Choose model",
            accelerator: "CmdOrCtrl+Shift+M",
            click: menu,
          },
          { label: "Stop reply", accelerator: "CmdOrCtrl+.", click: stop },
          { type: "separator" },
          { role: "close" },
        ],
      },
      { role: "editMenu" },
      {
        label: "View",
        submenu: [
          { role: "reload" },
          { type: "separator" },
          { role: "resetZoom" },
          { role: "zoomIn" },
          { role: "zoomOut" },
          { type: "separator" },
          { role: "togglefullscreen" },
        ],
      },
      { role: "windowMenu" },
    ]),
  );
  const reveal = () => {
    if (win.isMinimized()) win.restore();
    win.show();
    win.focus();
  };
  app.on("activate", reveal);
  app.on("second-instance", reveal);
  win.on("close", (e) => {
    if (!quitting) {
      e.preventDefault();
      panel?.close();
      win.hide();
    }
  });
  app.on("before-quit", () => {
    if (!quitting) {
      quitting = true;
      c.close();
      store.close();
    }
  });
  wc.on("render-process-gone", (_, detail) => {
    if (!quitting && detail.reason !== "clean-exit") wc.reload();
  });
  if (!hidden) win.once("ready-to-show", () => win.show());
  await win.loadFile(path.join(dir, "index.html"));
  return {
    win,
    c,
    store,
    state,
    settings,
    refresh,
    get panel() {
      return panel;
    },
  };
}
module.exports = { launch };
if (require.main === module)
  launch().catch((error) => {
    dialog.showErrorBox("Open Bot couldn’t start", error.message);
    app.exit(1);
  });
