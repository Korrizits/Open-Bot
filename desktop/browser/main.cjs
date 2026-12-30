"use strict";
const path = require("node:path");
const { randomUUID } = require("node:crypto");
const {
  app,
  BrowserWindow,
  dialog,
  WebContentsView,
  ipcMain,
  session,
  nativeTheme,
} = require("electron");
const { createPublicWebProxy, isPublicAddress } = require(
  app.isPackaged
    ? "../public-web-proxy.cjs"
    : "../../src/browser-seats/public-web-proxy.cjs",
);
const { Research } = require("./tasks.cjs");
const { publicUrl, makeQuestion, BrowserProfiles } = require("./policy.cjs");
const { isolate, protect, from } = require("../shell.cjs");
const address = (value) => publicUrl(value, isPublicAddress);

// No page script has access to the toolbar or an IPC bridge. Read text only in
// an isolated world, after the user asks to preview it. Skip form controls.
function excerpt() {
  const selected = getSelection()?.toString().trim();
  if (selected) return selected.slice(0, 16000);
  if (!document.body) return "";
  const it = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  const parts = [];
  let length = 0;
  for (let i = 0; i < 20000 && length < 16000; i++) {
    const node = it.nextNode();
    if (!node) break;
    const el = node.parentElement;
    if (
      !el ||
      el.closest(
        "script,style,noscript,input,textarea,form,select,button,[contenteditable],[hidden],[aria-hidden=true]",
      )
    )
      continue;
    const text = node.textContent?.trim();
    if (
      !text ||
      !el.checkVisibility({ visibilityProperty: true, opacityProperty: true })
    )
      continue;
    parts.push(text.slice(0, 16000 - length));
    length += text.length + 1;
  }
  return parts.join(" ");
}
const configured = new WeakSet();
function blockTraffic(profile) {
  profile.webRequest.onBeforeRequest((_, resume) => resume({ cancel: true }));
}
function partition(name) {
  const profile = session.fromPartition(name, {
    cache: false,
  });
  blockTraffic(profile);
  if (configured.has(profile)) return profile;
  configured.add(profile);
  profile.setPermissionCheckHandler(() => false);
  profile.setPermissionRequestHandler((_, name, cb) => cb(false));
  profile.setDevicePermissionHandler(() => false);
  profile.on("will-download", (e) => e.preventDefault());
  return profile;
}
async function sandbox(proxy, saved) {
  const transport = await proxy.listen();
  const profile = partition(saved || "openbot-browser-" + randomUUID());
  await profile.setProxy({
    mode: "fixed_servers",
    proxyRules: transport.server,
    proxyBypassRules: "<-loopback>",
  });
  profile.webRequest.onBeforeRequest(({ url, resourceType }, resume) => {
    if (resourceType !== "mainFrame" && /^(data:|blob:)/.test(url))
      return resume({ cancel: false });
    try {
      publicUrl(url, isPublicAddress, resourceType !== "mainFrame");
      resume({ cancel: false });
    } catch {
      resume({ cancel: true });
    }
  });
  return { profile, transport };
}

function bindBrowser({ win, web, store, coordinator, toast, focusAgent }) {
  const windows = new Map();
  const pending = new Set();
  const profiles = new BrowserProfiles(store);
  const releasing = new Map();
  const clearing = new Set();
  let closed = false;
  async function clearRetired(name) {
    if (clearing.has(name)) return;
    clearing.add(name);
    try {
      await releasing.get(name);
      const profile = partition(name);
      await profile.closeAllConnections();
      await profile.clearAuthCache();
      await profile.clearData();
      if (!closed) profiles.cleared(name);
      clearing.delete(name);
    } catch {
      if (!closed)
        toast(
          "Couldn’t clear saved website data. Open Bot will retry at startup.",
        );
    }
  }
  // Bind a link decision to the chat and profile shown in the native prompt.
  // Recheck after browser startup as well, before issuing any page request.
  function linkTarget() {
    const id = store.get("selected");
    if (!id) return null;
    const name = store.bot(id).name;
    const saved = profiles.saved(id);
    const previous = windows.get(id);
    const changed = () =>
      closed ||
      store.get("selected") !== id ||
      profiles.saved(id) !== saved ||
      store.bot(id).name !== name;
    return {
      name,
      saved: !!saved,
      async visit(url) {
        const message =
          "The chat or browser session changed. Open the link again.";
        if (changed() || windows.get(id) !== previous) throw Error(message);
        const href = address(url).href;
        const b = await open(id);
        if (changed() || !b || windows.get(id) !== b || b.saved !== saved)
          throw Error(message);
        if (b.task || b.preview || b.switching)
          throw Error("Finish your browser task or review first.");
        b.navigate(href);
      },
    };
  }
  async function open(id = store.get("selected")) {
    if (closed) return;
    if (!id) return toast("Choose a bot first.");
    if (pending.has(id)) return;
    const old = windows.get(id);
    if (old) {
      old.panel.show();
      return old;
    }
    const bot = store.bot(id);
    pending.add(id);
    const proxy = createPublicWebProxy();
    const saved = profiles.saved(id);
    let panel, content, active;
    try {
      if (saved) await releasing.get(saved);
      if (closed || !store.bots().some((b) => b.id === id)) return;
      const { profile, transport } = await sandbox(proxy, saved);
      active = profile;
      if (closed || !store.bots().some((b) => b.id === id)) {
        blockTraffic(profile);
        await proxy.close();
        return;
      }
      panel = new BrowserWindow({
        show: false,
        width: 1050,
        height: 750,
        minWidth: 660,
        minHeight: 485,
        title: bot.name + " · Private browser",
        titleBarStyle: process.platform === "win32" ? "default" : "hiddenInset",
        autoHideMenuBar: true,
        trafficLightPosition: { x: 16, y: 23 },
        backgroundColor: nativeTheme.shouldUseDarkColors
          ? "#181818"
          : "#fafafa",
        webPreferences: {
          ...web,
          partition: "browser-toolbar",
          preload: path.join(__dirname, "preload.cjs"),
        },
      });
      isolate(panel.webContents.session, __dirname);
      protect(panel);
      const view = new WebContentsView({
        webPreferences: {
          ...web,
          session: profile,
          spellcheck: false,
          devTools: false,
          disableDialogs: true,
          plugins: false,
          navigateOnDragDrop: false,
          webviewTag: false,
          autoplayPolicy: "document-user-activation-required",
        },
      });
      content = view.webContents;
      content.on("before-input-event", (e, input) => {
        if (
          input.type === "keyDown" &&
          (input.meta || input.control) &&
          input.key.toLowerCase() === "l"
        ) {
          e.preventDefault();
          panel.webContents.focus();
          panel.webContents.send("browser:location");
        }
      });
      content.setWebRTCIPHandlingPolicy("disable_non_proxied_udp");
      content.on("login", (event, _details, auth, reply) => {
        event.preventDefault();
        if (
          auth.isProxy &&
          auth.host === transport.host &&
          auth.port === transport.port
        )
          reply(transport.username, transport.password);
        else reply();
      });
      content.on("will-frame-navigate", (e) => {
        try {
          address(e.url);
        } catch {
          e.preventDefault();
        }
      });
      content.on("will-prevent-unload", (e) => e.preventDefault());
      content.on("will-attach-webview", (e) => e.preventDefault());
      content.setWindowOpenHandler(() => ({ action: "deny" }));
      content.setAudioMuted(true);
      panel.contentView.addChildView(view);
      let taskbar = false;
      const layout = () => {
        const [width, height] = panel.getContentSize();
        view.setBounds({
          x: 0,
          y: taskbar ? 106 : 62,
          width,
          height: Math.max(1, height - (taskbar ? 106 : 62)),
        });
      };
      layout();
      panel.on("resize", layout);
      view.setVisible(false);
      const b = {
        id,
        saved,
        panel,
        content,
        view,
        preview: null,
        url: "",
        loading: false,
        error: "",
      };
      windows.set(id, b);
      b.refresh = () => {
        if (panel.isDestroyed() || content.isDestroyed()) return;
        const { navigationHistory: h } = content;
        const visible = !!b.url && !b.preview && !b.error && !b.task?.pending;
        taskbar = !!b.task && !b.task.pending && !b.preview;
        layout();
        view.setVisible(visible);
        const state = {
          name: bot.name,
          saved: !!saved,
          task: b.task?.state || null,
          auto: !!b.auto,
          url: b.url,
          loading: b.loading,
          error: b.error,
          back: h.canGoBack(),
          forward: h.canGoForward(),
          visible,
        };
        panel.webContents.send("browser:state", state);
        return state;
      };
      b.navigate = (raw, auto = false) => {
        const url = address(raw).href;
        b.auto = auto ? randomUUID() : null;
        const token = b.auto;
        b.error = "";
        b.loading = true;
        b.refresh();
        content
          .loadURL(url)
          .then(() => {
            if (!token) return;
            setTimeout(() => {
              if (
                b.auto !== token ||
                !b.task ||
                b.preview ||
                panel.isDestroyed()
              )
                return;
              b.auto = null;
              b.refresh();
              if (!b.error && !b.loading && b.url)
                panel.webContents.send("browser:review", b.task.id);
            }, 550);
          })
          .catch((e) => {
            if (b.auto === token) b.auto = null;
            if (
              e.code !== "ERR_ABORTED" &&
              !panel.isDestroyed() &&
              !content.isLoadingMainFrame()
            ) {
              b.error =
                "Couldn’t open this site. Check the public address and your connection.";
              b.loading = false;
              b.refresh();
            }
          });
      };
      function update() {
        b.loading = content.isLoadingMainFrame();
        try {
          b.url = address(content.getURL()).href;
        } catch {
          b.url = "";
        }
        b.refresh();
      }
      for (const event of [
        "did-start-loading",
        "did-stop-loading",
        "did-navigate",
        "did-navigate-in-page",
      ])
        content.on(event, update);
      content.on("did-fail-load", (_event, code, _message, _url, main) => {
        if (main && code !== -3) {
          b.error =
            "Couldn’t load this page. Check the address or try another site.";
          b.refresh();
        }
      });
      content.on("render-process-gone", () => {
        b.error = "The web page closed unexpectedly. Enter a URL to try again.";
        b.refresh();
      });
      panel.on("closed", () => {
        windows.delete(id);
        b.task?.cancel();
        blockTraffic(profile);
        if (!content.isDestroyed())
          content.close({ waitForBeforeUnload: false });
        proxy.close().catch(() => {});
        if (saved) {
          profile.flushStorageData();
          releasing.set(
            saved,
            Promise.all([
              profile.closeAllConnections(),
              profile.cookies.flushStore(),
            ])
              .catch(() => {
                if (!closed)
                  toast("Couldn’t finish saving the browser session.");
              })
              .finally(() => releasing.delete(saved)),
          );
        } else {
          profile
            .closeAllConnections()
            .then(() => profile.clearData())
            .catch(() => {});
        }
      });
      panel.webContents.on("did-start-loading", () => {
        b.preview = null;
        b.task?.cancel();
        view.setVisible(false);
      });
      panel.once("ready-to-show", () => {
        panel.show();
        panel.webContents.focus();
      });
      await panel.loadFile(path.join(__dirname, "index.html"));
      if (!panel.isDestroyed()) return b;
    } catch (e) {
      if (active) blockTraffic(active);
      if (panel && !panel.isDestroyed()) panel.destroy();
      if (content && !content.isDestroyed())
        content.close({ waitForBeforeUnload: false });
      await proxy.close().catch(() => {});
      if (!closed) toast("Couldn’t start the private browser. " + e.message);
    } finally {
      pending.delete(id);
    }
  }
  async function research({ id, plan, route, signal }) {
    if (signal.aborted) return null;
    const b = await open(id);
    if (signal.aborted || closed) return null;
    if (!b || b.task || b.preview || b.switching)
      throw Error("Finish the current page review, then try again.");
    const task = new Research(plan, isPublicAddress, route, signal, () => {
      if (b.task !== task) return;
      b.task = null;
      b.preview = null;
      if (b.auto && !b.content.isDestroyed()) b.content.stop();
      b.auto = null;
      b.refresh();
    });
    b.task = task;
    b.panel.show();
    b.panel.webContents.focus();
    b.refresh();
    return task.promise;
  }
  ipcMain.handle("browser:request", async (event, action, data) => {
    const b = [...windows.values()].find((item) => from(item.panel, event));
    if (!b || closed) return { error: "This browser is closed." };
    const { content, id, panel } = b;
    try {
      if (action === "load") return { state: b.refresh() };
      if (b.switching) throw Error("Finish choosing a browser session first.");
      if (action === "session") {
        if (b.task || b.preview)
          throw Error("Finish your browser task or review first.");
        b.switching = true;
        try {
          const { response } = await dialog.showMessageBox(panel, {
            type: "question",
            buttons: [
              "Cancel",
              b.saved ? "Clear and switch" : "Save future sessions",
            ],
            defaultId: 0,
            cancelId: 0,
            message: b.saved
              ? "Clear this chat’s saved website data?"
              : "Keep website data for this chat?",
            detail: b.saved
              ? "This closes the page, removes saved cookies and site storage, and opens a temporary browser. Messages stay in the chat."
              : "A new, blank browser will save cookies and site storage on this device. Approved visits in this chat may use your signed-in accounts. The current temporary session will be discarded.",
          });
          if (response !== 1 || closed || panel.isDestroyed()) return {};
          if (b.saved) profiles.forget(id);
          else profiles.enable(id);
          panel.destroy();
          if (b.saved) void clearRetired(b.saved);
          void open(id);
          return {};
        } finally {
          b.switching = false;
        }
      }
      if (action === "approve") {
        if (
          !b.task ||
          b.task.id !== data?.id ||
          store.destinations(id).route !== b.task.route
        )
          throw Error("The request changed. Cancel and ask again.");
        b.navigate(b.task.approve(), true);
        return {};
      }
      if (action === "takeover") {
        b.auto = null;
        b.preview = null;
        b.refresh();
        return {};
      }
      if (b.task?.pending && action !== "cancel")
        throw Error("Review the proposed website before continuing.");
      if (action === "cancel") {
        b.task?.cancel();
        b.preview = null;
        b.refresh();
        return {};
      }
      if (action === "send") {
        if (!b.preview) throw Error("Preview this page first.");
        if (store.destinations(id).route !== b.preview.route)
          throw Error("Your model changed. Cancel and preview the page again.");
        if (b.task) {
          if (
            b.preview.request !== b.task.id ||
            b.preview.route !== b.task.route
          )
            throw Error("The recipient changed. Cancel and try again.");
          if (!b.task.submit(b.preview, data)) {
            b.preview = null;
            b.refresh();
            return { next: true };
          }
        } else {
          const prompt = makeQuestion(b.preview, data);
          coordinator.send({ agentId: id, clientNonce: randomUUID(), prompt });
        }
        b.preview = null;
        b.refresh();
        focusAgent(id);
        win.show();
        return { sent: true };
      }
      if (b.preview) throw Error("Finish reviewing this page first.");
      if (action === "preview") {
        if (!b.url || b.loading || b.error)
          throw Error("Open a page and wait for it to finish loading.");
        const before = address(b.url);
        const task = b.task;
        b.auto = null;
        const text = await content.executeJavaScriptInIsolatedWorld(1001, [
          { code: "(" + excerpt.toString() + ")()" },
        ]);
        if (
          panel.isDestroyed() ||
          b.switching ||
          b.task !== task ||
          b.preview ||
          content.getURL() !== before.href ||
          b.loading
        )
          throw Error("The page changed. Preview it again.");
        if (!text)
          throw Error(
            "No text found. Select some text on the page and try again.",
          );
        const dest = store.destinations(id);
        if (task && dest.route !== task.route)
          throw Error(
            "The model changed. End the browser request and ask again.",
          );
        const length = Math.floor(
          (dest.onDevice ? 4600 : 16000) / (task?.total || 1),
        );
        b.preview = {
          origin: before.origin,
          route: dest.route,
          request: task?.id,
          limit: length,
        };
        b.refresh();
        return {
          preview: {
            origin: before.origin,
            text: text.slice(0, length),
            question: task?.question,
            model: dest.model,
            limit: length,
          },
        };
      }
      b.auto = null;
      if (action === "navigate") b.navigate(data);
      else if (action === "back") content.navigationHistory.goBack();
      else if (action === "forward") content.navigationHistory.goForward();
      else if (action === "reload") {
        b.error = "";
        content.reload();
      } else if (action === "stop") content.stop();
      else throw Error("Unsupported action.");
      return {};
    } catch (error) {
      return { error: error.message };
    }
  });
  ipcMain.on("openbot:browser", (e) => {
    if (from(win, e)) open();
  });
  const prune = () => {
    if (
      closed ||
      (!windows.size && !profiles.active.size && !profiles.retired.length)
    )
      return;
    const ids = new Set(store.bots().map((b) => b.id));
    for (const [id, b] of windows) if (!ids.has(id)) b.panel.destroy();
    profiles.prune(ids);
    for (const name of profiles.retired) void clearRetired(name);
  };
  prune();
  const close = () => {
    closed = true;
    for (const b of windows.values()) b.panel.destroy();
  };
  return { open, linkTarget, research, prune, close };
}
module.exports = { bindBrowser };
