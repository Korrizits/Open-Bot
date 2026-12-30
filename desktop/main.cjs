"use strict";
const path = require("node:path");
const fs = require("node:fs");
const {
  app,
  BrowserWindow,
  dialog,
  shell,
  ipcMain,
  Menu,
  Notification,
  safeStorage,
  nativeTheme,
} = require("electron");
const { Store, string } = require("./store.cjs");
const { Files } = require("./files.cjs");
const { replyAlerts } = require("./alerts.cjs");
const { Coordinator } = require("./coordinator.cjs");
const { bindVoice } = require("./voice/main.cjs");
const { bindBrowser } = require("./browser/main.cjs");
const { bindShell, isolate, protect, from } = require("./shell.cjs");
const results = require("./results.cjs");
const { duplicate, reset } = require("./profiles.cjs");
const { validate, listModels, generate, presets } = require("./models.cjs");

const {
  checkRelease,
  targetFor,
  desktopRelease,
} = require("./compatibility.cjs");
const windows = process.platform === "win32";
const assets = app.isPackaged
  ? process.resourcesPath
  : path.resolve(__dirname, "../build/desktop");
const helper = path.join(assets, windows ? "Offline" : "OnDevice");
app.setName("Open Bot");
process.umask(0o077);
process.env.SAND_DISABLE_TELEMETRY = "1";
process.env.SAND_DISABLE_ANALYTICS = "1";

async function launch({
  profile = app.commandLine.getSwitchValue("user-data-dir") ||
    path.join(app.getPath("appData"), "Open Bot Desktop"),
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
  const accounts = new (require("./accounts.cjs").Accounts)(
    profile,
    path.join(
      assets,
      "cliproxy",
      windows ? "cli-proxy-api.exe" : "cli-proxy-api",
    ),
  );
  require("./models.cjs").setAccounts(accounts);
  app.once("will-quit", () => accounts.close());
  const packagedSetup =
    app.isPackaged && require("./package.json").setup === true;
  const setup = packagedSetup
    ? await require("./setup/main.cjs").prepareWorkspace(profile)
    : null;
  if (packagedSetup && !setup) {
    app.quit();
    return;
  }
  const dir = setup?.dir || path.join(assets, "ui");
  const bridge = setup?.bridge || dir;
  if (!fs.existsSync(path.join(dir, "index.html")))
    throw Error("Run npm run desktop:prepare before starting Open Bot.");
  const ui = JSON.parse(
    fs.readFileSync(path.join(bridge, "interface.json"), "utf8"),
  );
  app.setAboutPanelOptions({
    applicationName: "Open Bot",
    applicationVersion: require("./package.json").version,
    credits: "Independent local workspace · Grok Bot interface " + ui.version,
    copyright: "Open Bot contributors",
  });
  const store = new Store(path.join(profile, "workspace.sqlite"), safeStorage, {
    onDevice: !windows,
    offline:
      windows && fs.existsSync(path.join(helper, "llama-completion.exe")),
  });
  const files = new Files(
    path.join(profile, "files"),
    windows
      ? require("./pdf/main.cjs").reader(assets)
      : path.join(assets, "PDFText"),
  );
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
    titleBarStyle: windows ? "default" : "hiddenInset",
    autoHideMenuBar: windows,
    trafficLightPosition: { x: 19, y: 22 },
    backgroundColor: nativeTheme.shouldUseDarkColors ? "#191919" : "#fafafa",
    webPreferences: {
      ...web,
      preload: path.join(bridge, "preload.cjs"),
      partition: "persist:workspace",
      backgroundThrottling: !hidden,
    },
  });
  setup?.win?.destroy();
  const wc = win.webContents;
  protect(win);
  isolate(wc.session, dir);
  let panel,
    browser,
    quitting = false;
  const send = (channel, value) => {
    if (!quitting && !wc.isDestroyed()) wc.send(channel, value);
  };
  const toast = (text) => send("openbot:toast", text);
  function focusAgent(id) {
    c.select(id);
    send("dune-rpc:main:e:focus-agent", { id });
  }
  const alerts = replyAlerts({
    Notification,
    viewing: (id) =>
      win.isFocused() && win.isVisible() && store.get("selected") === id,
    open(id) {
      if (quitting || !store.bots().some((b) => b.id === id)) return;
      focusAgent(id);
      reveal();
    },
    unavailable: () =>
      toast("Check notification permissions for Open Bot in System Settings."),
  });
  function state(full = true) {
    const id = store.get("selected");
    const bot = id ? store.bot(id) : null;
    const models = store.models();
    const modelId = store.modelId(id);
    return {
      ...(full
        ? {
            bots: store.bots().map((b) => ({
              id: b.id,
              name: b.name,
              isGroup: b.isGroup,
              instructions: b.instructions || "",
              model: models.find((m) => m.id === store.modelId(b.id))?.name,
            })),
            routines: c.routines.list(),
            library: bot && !bot.isGroup ? c.library.snapshot(id) : null,
            recipients: id ? store.destinations(id).model : null,
          }
        : {}),
      windows,
      bot: bot?.name,
      group: !!bot?.isGroup,
      selected: id,
      defaultId: store.modelId(),
      override: id ? store.get("model:" + id) : null,
      models,
      modelId,
      model: bot?.isGroup
        ? "Group models"
        : models.find((m) => m.id === modelId)?.name || "Connect model",
      busy: c.active.has(id),
    };
  }
  function refresh() {
    if (quitting) return;
    browser?.prune();
    alerts.prune(() => store.bots());
    const s = state(!!panel);
    send("openbot:state", { model: s.model, busy: s.busy });
    if (panel && !panel.isDestroyed())
      panel.webContents.send("models:state", s);
  }
  let c;
  c = new Coordinator(store, {
    helper,
    attachments: files,
    research: (request) => browser.research(request),
    async confirmImage({ model, host, description, signal }) {
      const { response } = await dialog.showMessageBox(win, {
        type: "question",
        message: "Generate an image with " + model + "?",
        detail:
          "Only the description below goes to " +
          host +
          ". Your provider may charge for this request.\n\n" +
          description,
        buttons: ["Cancel", "Generate image"],
        cancelId: 0,
        defaultId: 0,
        signal,
      });
      return response === 1;
    },
    async confirmHandoff({ sender, receiver, destination, text, signal }) {
      const result = await dialog.showMessageBox(win, {
        type: "question",
        message: "Send this task from " + sender + " to " + receiver + "?",
        detail:
          destination +
          " will receive the task below and the receiving bot’s instructions. No other chat history or personal memories are included. The reply will appear in both chats.\n\n" +
          text,
        buttons: ["Cancel", "Send task"],
        defaultId: 0,
        cancelId: 0,
        signal,
      });
      return result.response === 1;
    },
    infer,
    notify(event, value) {
      if (quitting) return;
      if (event === "queued") return toast(value);
      if (event === "error") {
        if (windows && value === "Choose a model in Models.") settings();
        return toast(value);
      }
      if (event === "showResults") {
        if (store.get("selected") === value.id)
          settings({ view: "results", draft: value });
        return;
      }
      if (event === "draftRoutine") {
        if (store.get("selected") === value.id)
          settings({ view: "routines", draft: value });
        return;
      }
      if (event === "finished") return alerts.show(value.id, value.failed);
      if (c) refresh();
    },
  });
  const ticker = setInterval(() => {
    try {
      c.routines.tick();
    } catch (error) {
      toast(error.message);
    }
  }, 15000);
  if (trace) {
    const call = c.call.bind(c);
    c.call = (method, a) => {
      trace(method, a);
      return call(method, a);
    };
  }
  let currentPage = "models";
  function settings(page = "models") {
    currentPage = page;
    if (!win.isVisible() && !hidden) win.show();
    if (panel && !panel.isDestroyed()) {
      panel.webContents.send("models:page", currentPage);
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
      titleBarStyle: windows ? "default" : "hiddenInset",
      autoHideMenuBar: windows,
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
      accounts.cancel();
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
    const s = state(false);
    if (!s.models.length) return settings();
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
      { label: "Connect or manage models…", click: () => settings() },
      { label: "Check for updates…", click: updates },
      automaticItem(),
      { type: "separator" },
      {
        label: "Bot instructions…",
        enabled: !!s.bot,
        click: () => settings("bot"),
      },
      {
        label: "Memory & skills…",
        enabled: !!s.bot && !s.group,
        click: () => settings("library"),
      },
      { label: "New group…", click: () => settings("group") },
      {
        label: "Routines…",
        enabled: !!s.bot,
        click: () => settings("routines"),
      },
    );
    Menu.buildFromTemplate(template).popup({ window: win });
  }
  async function manageBot(action, id, parent) {
    if (!id || store.get("selected") !== id)
      throw Error("Select the bot again.");
    const bot = store.bot(id);
    const copy = action === "duplicate";
    if (copy && bot.isGroup)
      throw Error("Choose an individual bot to duplicate.");
    const { response } = await dialog.showMessageBox(parent, {
      type: copy ? "question" : "warning",
      message: copy
        ? "Duplicate " + bot.name + "?"
        : "Reset the conversation with " + bot.name + "?",
      detail: copy
        ? "Copies saved instructions, avatar, model, voice and enabled skills. Routines start paused. Chats, files and personal memories stay with the original bot."
        : "This deletes messages and stops the current reply. Files, saved memories, skills, routines and bot settings stay on this computer. This cannot be undone.",
      buttons: ["Cancel", copy ? "Duplicate" : "Reset conversation"],
      defaultId: 0,
      cancelId: 0,
    });
    if (!response || quitting) return false;
    if (store.get("selected") !== id)
      throw Error("The selected bot changed. Try again.");
    if (copy) {
      const bot = duplicate(c, id);
      send("dune-rpc:main:e:focus-agent", { id: bot.id });
    } else {
      reset(c, id);
      wc.reload();
    }
    return true;
  }
  const manage = (action) =>
    manageBot(action, store.get("selected"), win).catch((e) =>
      toast(e.message),
    );
  ipcMain.handle("models:request", async (e, action, input) => {
    if (!from(panel, e)) return { error: "Unexpected window." };
    try {
      if (action === "load")
        return {
          state: state(),
          presets,
          accounts: accounts.labels,
          page: currentPage,
        };
      if (action === "login") return await accounts.login(input.account);
      if (action === "loginStatus") return accounts.status(input.account);
      if (action === "loginCancel") {
        accounts.cancel();
        return {};
      }
      if (action === "reveal") {
        shell.showItemInFolder(path.join(profile, "workspace.sqlite"));
        return { state: state() };
      }
      if (action === "results") {
        if (input.id !== store.get("selected"))
          throw Error("Select the conversation again.");
        return { state: state(), ...results.recent(store, input.id) };
      }
      if (action === "saveResult") {
        const saved = await results.save(
          {
            parent: panel,
            dialog,
            store,
            files,
            print: require("./office/print.cjs").print,
          },
          input,
        );
        return { saved, state: state() };
      }
      if (action === "export") {
        const id = string(input.id, 200);
        const bot = store.bot(id);
        const file =
          bot.name
            .replace(/[^\p{L}\p{N} _-]/gu, "_")
            .trim()
            .slice(0, 60) || "Chat";
        const { filePath, canceled } = await dialog.showSaveDialog(panel, {
          title: "Export conversation text",
          defaultPath: file + ".txt",
          filters: [{ name: "Plain text", extensions: ["txt"] }],
        });
        if (!canceled && filePath)
          await fs.promises.writeFile(filePath, store.exportChat(id), {
            mode: 0o600,
          });
        return { state: state(), saved: !canceled && !!filePath };
      }
      if (action === "library") {
        if (store.get("selected") !== input.id)
          throw Error("The selected bot changed. Open Memory & skills again.");
        store.transaction(() => c.library.modify(input.id, input));
        refresh();
        return { state: state() };
      }
      if (action === "duplicate" || action === "reset") {
        const changed = await manageBot(action, input.id, panel);
        return { changed, state: state() };
      }
      if (action === "instructions") {
        store.update(input.id, {
          instructions: string(input.text, 6000, true).trim(),
        });
        refresh();
        return { state: state() };
      }
      if (action === "group") {
        if (
          !Array.isArray(input.memberIds) ||
          new Set(input.memberIds).size < 2
        )
          throw Error("Choose at least two bots.");
        const created = c.create(
          { name: string(input.name, 100), memberIds: input.memberIds },
          true,
        );
        send("dune-rpc:main:e:focus-agent", { id: created.agentId });
        return { state: state() };
      }
      if (
        [
          "createAgentAutomation",
          "updateAgentAutomation",
          "deleteAgentAutomation",
          "setAgentAutomationEnabled",
          "runAgentAutomationNow",
        ].includes(action)
      ) {
        c.routines.call(action, input);
        return { state: state() };
      }
      if (action === "save") {
        const id = store.transaction(() => {
          const saved = store.saveModel(input);
          if (input.scope === "bot")
            store.choose(string(input.botId, 200), saved);
          else if (input.scope === "default") store.choose(null, saved);
          else if (input.scope !== "none") throw Error("Choose a model scope.");
          if (input.provider === "account")
            accounts.commit(input.base, input.model);
          return saved;
        });
        if (input.id)
          c.reconcileConnection(id, !!(input.key || input.clearKey));
        refresh();
        return { state: state(), id };
      }
      if (action === "delete") {
        const previous = store.models().find((m) => m.id === input.id);
        store.removeModel(input.id);
        if (
          previous?.provider === "account" &&
          !store
            .models()
            .some((m) => m.provider === "account" && m.base === previous.base)
        )
          accounts.forget(previous.base);
        c.reconcileConnection(input.id);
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
        if (
          config.provider === "account" &&
          accounts.pending?.ids &&
          accounts.pending.id ===
            require("./accounts.cjs").accountFor(config.base)
        ) {
          Object.assign(config, await accounts.start(accounts.pending), {
            provider: "custom",
          });
        }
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
  const updater = require("./updates.cjs");
  const updateDir = path.join(profile, "updates");
  const preference = path.join(updateDir, "automatic");
  const installed =
    packagedSetup &&
    (windows
      ? process.arch === "x64" &&
        !!process.env.LOCALAPPDATA &&
        path.dirname(process.execPath).toLowerCase() ===
          path
            .join(process.env.LOCALAPPDATA, "Programs", "Open Bot Desktop")
            .toLowerCase()
      : process.arch === "arm64" &&
        [
          "/Applications",
          path.join(app.getPath("home"), "Applications"),
        ].includes(path.resolve(process.execPath, "../../../..")) &&
        path.basename(path.resolve(process.execPath, "../../..")) ===
          "Open Bot.app");
  let automatic = installed && fs.existsSync(preference);
  let pending = null,
    download = null;
  async function stageUpdate() {
    if (!installed || quitting || pending || download) return;
    download = new AbortController();
    try {
      const update = await updater.check({
        dir: updateDir,
        current: require("./package.json").version,
        signal: download.signal,
      });
      if (update && !download.signal.aborted && !quitting) {
        pending = update;
        toast(
          "Open Bot " +
            update.version +
            " is verified and will install when you quit.",
        );
      }
    } catch {
      if (!quitting && !download.signal.aborted)
        toast(
          "Update unavailable or could not be verified. Your installation is unchanged.",
        );
    } finally {
      download = null;
    }
  }
  function automaticItem() {
    return {
      id: "openbot-auto",
      label: "Automatic updates on quit",
      type: "checkbox",
      enabled: installed,
      checked: automatic,
      click(item) {
        try {
          fs.mkdirSync(updateDir, { recursive: true, mode: 0o700 });
          if (item.checked) fs.writeFileSync(preference, "enabled");
          else fs.rmSync(preference, { force: true });
          automatic = item.checked;
          if (automatic) void stageUpdate();
          else {
            download?.abort();
            if (pending) fs.rmSync(pending.file, { force: true });
            pending = null;
          }
        } catch {
          toast("Could not change automatic updates.");
        }
        const entry =
          Menu.getApplicationMenu()?.getMenuItemById("openbot-auto");
        if (entry) entry.checked = automatic;
      },
    };
  }
  const updateTimer = setInterval(
    () => {
      if (automatic) void stageUpdate();
    },
    24 * 60 * 60 * 1000,
  );
  updateTimer.unref();
  app.once("will-quit", () => {
    clearInterval(updateTimer);
    download?.abort();
    if (pending) updater.install(pending);
  });
  let checking = false;
  async function updates() {
    if (checking) return;
    checking = true;
    try {
      const version = require("./package.json").version;
      const { response } = await dialog.showMessageBox(win, {
        type: "info",
        buttons: ["Cancel", "Check now"],
        cancelId: 0,
        defaultId: 1,
        message: "Open Bot " + version + " · Grok Bot interface " + ui.version,
        detail:
          "Check GitHub and the official download service for current versions? No chat, model or account details are sent.",
      });
      if (!response || quitting) return;
      const [release, stable] = await Promise.allSettled([
        fetch(
          "https://api.github.com/repos/Korrizits/Open-Bot/releases?per_page=50",
          {
            credentials: "omit",
            redirect: "error",
            signal: AbortSignal.timeout(15000),
          },
        ).then(async (res) => {
          if (!res.ok) throw Error("GitHub is unavailable.");
          return desktopRelease(await res.json(), targetFor());
        }),
        checkRelease(targetFor()),
      ]);
      if (quitting) return;
      const available =
        installed &&
        release.value &&
        updater.newer(release.value, version) &&
        !pending &&
        !download;
      const update = await dialog.showMessageBox(win, {
        type: "info",
        buttons: available
          ? ["Done", "Open releases", "Install on quit"]
          : ["Done", "Open releases"],
        cancelId: 0,
        defaultId: 0,
        message: "Release versions",
        detail:
          "Open Bot " +
          version +
          " installed · " +
          (release.value
            ? release.value + " on GitHub"
            : "GitHub unavailable") +
          "\nGrok Bot interface " +
          ui.version +
          " installed · " +
          (stable.value
            ? stable.value + " from the vendor"
            : "Check unavailable") +
          "\n\n" +
          (pending
            ? "Open Bot " + pending.version + " will install on quit."
            : download
              ? "Downloading and verifying the update."
              : available
                ? "Install on quit downloads and verifies Open Bot now. The interface is managed separately."
                : "Only reviewed interface versions can be loaded."),
      });
      if (update.response === 2) void stageUpdate();
      if (update.response === 1)
        await shell.openExternal(
          "https://github.com/Korrizits/Open-Bot/releases",
        );
    } catch {
      if (!quitting) toast("Could not check for updates. Please try again.");
    } finally {
      checking = false;
    }
  }
  for (const [name, fn] of Object.entries({
    menu,
    stop,
    ready: refresh,
    hide: () => win.hide(),
    about: () => app.showAboutPanel(),
    updates,
    privacy: () => settings("privacy"),
    settings,
    routines: () => settings("routines"),
    instructions: () => settings("bot"),
  }))
    ipcMain.on("openbot:" + name, (e) => {
      if (from(win, e)) fn();
    });
  browser = bindBrowser({
    win,
    web,
    store,
    coordinator: c,
    toast,
    focusAgent,
  });
  bindShell({
    win,
    dir: bridge,
    coordinator: c,
    store,
    files,
    toast,
    settings,
    updates,
    trace,
    browser,
    synthesize: (text) => voice.synthesize(text),
  });
  const voice = bindVoice({
    win,
    assets,
    web,
    coordinator: c,
    store,
    send,
    toast,
  });
  const newBot = () => {
    reveal();
    send("openbot:new");
  };
  Menu.setApplicationMenu(
    Menu.buildFromTemplate([
      {
        label: "Open Bot",
        submenu: [
          { role: "about" },
          { label: "Check for updates…", click: updates },
          automaticItem(),
          { type: "separator" },
          {
            label: "Models…",
            accelerator: "CmdOrCtrl+Shift+,",
            click: () => settings(),
          },
          { label: "Bot instructions…", click: () => settings("bot") },
          { label: "Memory & skills…", click: () => settings("library") },
          { label: "Routines…", click: () => settings("routines") },
          { label: "Privacy & data…", click: () => settings("privacy") },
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
            label: "New group…",
            accelerator: "CmdOrCtrl+Shift+G",
            click: () => settings("group"),
          },
          {
            label: "Choose model",
            accelerator: "CmdOrCtrl+Shift+M",
            click: menu,
          },
          {
            label: "Files && replies…",
            accelerator: "CmdOrCtrl+Shift+S",
            click: () => settings("results"),
          },
          { label: "Duplicate Bot…", click: () => manage("duplicate") },
          { label: "Reset conversation…", click: () => manage("reset") },
          { type: "separator" },
          { label: "Stop reply", accelerator: "CmdOrCtrl+.", click: stop },
          {
            label: "Private browser…",
            accelerator: "CmdOrCtrl+Shift+B",
            click: () => browser.open(),
          },
          { label: "Voice input…", click: () => voice.open("input") },
          { label: "Voice chat…", click: () => voice.open("chat") },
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
  win.on("focus", refresh);
  win.on("close", (e) => {
    if (windows && !quitting) {
      app.quit();
      return;
    }
    if (!quitting) {
      e.preventDefault();
      panel?.close();
      voice.close();
      win.hide();
    }
  });
  app.on("before-quit", () => {
    if (!quitting) {
      quitting = true;
      clearInterval(ticker);
      alerts.close();
      browser.close();
      voice.close();
      c.close();
      store.close();
    }
  });
  wc.on("render-process-gone", (_, detail) => {
    if (!quitting && detail.reason !== "clean-exit") wc.reload();
  });
  if (!hidden) win.once("ready-to-show", () => win.show());
  await win.loadFile(path.join(dir, "index.html"));
  if (automatic) void stageUpdate();
  if (windows && !hidden && !store.models().length) settings();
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
