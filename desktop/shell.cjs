"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { fileURLToPath } = require("node:url");
const {
  ipcMain,
  MessageChannelMain,
  nativeTheme,
  dialog,
  shell,
  screen,
} = require("electron");
const { mime } = require("./files.cjs");
const { generateImage } = require("./models.cjs");
const version = require("./package.json").version;

const isolated = new WeakSet();
function isolate(session, directory) {
  if (isolated.has(session)) return;
  isolated.add(session);
  const roots = [path.resolve(directory)];
  if (process.platform === "win32") {
    // Chromium expands short Windows path components before dispatch. Resolve
    // the known disk directory only; never probe an arbitrary requested path.
    const match = /^(.+?)\\[^\\]+\.asar(?:\\|$)/i.exec(directory);
    const ancestor = match?.[1] || directory;
    roots.push(
      path.join(
        fs.realpathSync.native(ancestor),
        path.relative(ancestor, directory),
      ),
    );
  }
  function inside(url) {
    if (!url.startsWith("file:")) return false;
    try {
      const parsed = new URL(url);
      if (parsed.hostname) return false;
      const file = fileURLToPath(parsed);
      return roots.some((root) => {
        const rel = path.relative(root, file);
        return (
          !!rel &&
          rel !== ".." &&
          !rel.startsWith(".." + path.sep) &&
          !path.isAbsolute(rel)
        );
      });
    } catch {
      return false;
    }
  }
  // Model calls run in the main process. Neither renderer can send network
  // requests, load remote pixels, or navigate to neighboring files.
  session.webRequest.onBeforeRequest((details, callback) => {
    const url = details.url;
    callback({
      cancel:
        !inside(url) && !url.startsWith("blob:") && !url.startsWith("data:"),
    });
  });
  session.setPermissionCheckHandler(() => false);
  session.setPermissionRequestHandler((wc, name, cb) => cb(false));
  session.on("will-download", (event) => event.preventDefault());
}
function protect(win) {
  const wc = win.webContents;
  wc.setWindowOpenHandler(() => ({ action: "deny" }));
  wc.on("will-navigate", (e) => e.preventDefault());
  wc.on("will-attach-webview", (e) => e.preventDefault());
  wc.on("will-frame-navigate", (e) => e.preventDefault());
  win.on("page-title-updated", (e) => e.preventDefault());
}
function from(win, e) {
  return (
    !!win &&
    !win.isDestroyed() &&
    e.sender === win.webContents &&
    e.senderFrame === win.webContents.mainFrame
  );
}
function imageData(bytes) {
  const type = mime(bytes);
  if (!type?.startsWith("image/") || bytes.length > 8388608)
    throw Error("Choose a PNG, JPEG or WebP image up to 8 MB.");
  return "data:" + type + ";base64," + bytes.toString("base64");
}
function bindShell({
  win,
  dir,
  coordinator: c,
  store: s,
  files,
  toast,
  settings,
  browser,
  synthesize,
  updates,
  trace,
}) {
  const wc = win.webContents;
  const boot = () => ({
    mainEdge: "served",
    language: { resolved: "en", preference: "system" },
    theme: {
      preference: nativeTheme.themeSource,
      resolved: nativeTheme.shouldUseDarkColors ? "dark" : "light",
    },
    clickableCursor: true,
    isAssistiveTechEnabled: false,
    isEgressTunnelEnabled: false,
    isWebauthnProxyEnabled: false,
    websiteUrl: "https://github.com/Korrizits/Open-Bot",
    experiments: { featureGates: {}, dynamicConfigs: {} },
  });
  nativeTheme.themeSource = s.get("theme") || "system";
  const profile = {
    kind: "logged-in",
    authId: "local",
    name: "Local workspace",
    email: "local@openbot.invalid",
  };
  const values = {
    getOktaBotCreateAvailability: { kind: "unavailable" },
    getCursorAuthStatus: profile,
    getCursorLoginFlight: { kind: "idle" },
    getCursorTrainingSetting: {},
    getCursorTrainingOptIn: { status: "unavailable" },
    getCursorSelectedTeam: { selectedTeamId: null },
    getCursorPrReviewPreferences: {},
    getCursorUnifyCta: { kind: "none" },
    getUpdateStatus: {
      state: { type: "idle" },
      currentVersion: version,
      currentTrack: "stable",
      delivery: "package-manager",
      trackOverride: null,
      buildDefaultTrack: null,
      availableTracks: ["stable"],
      isTrackManagedByPolicy: false,
      isBelowMinimumVersion: false,
      isBelowVersionFloor: false,
      autoUpdateWhenIdle: false,
    },
    getBoxHostPhase: "settled",
    getMcpState: { servers: [], connections: [], catalog: [] },
    getSandMachines: { machines: [], currentMachineRemoved: false },
    getEgressTunnelStatus: { kind: "disabled" },
    getTeamMemberPolicy: {},
    getComputerProxyAccess: {},
    getTeamNetworkAccess: {},
    getMicrosoftTeamsAccountLinkStatus: { kind: "disconnected" },
    getLocalPitmanState: { session: null },
    getLocalComputerPreviews: [],
    getOnboardingSeen: true,
    getGrokBotTermsRecord: { seenAtMs: null },
    listGrokBotTeamAgents: [],
    listGrokBotConnections: [],
    getClickableCursor: true,
    hasMigratedClientPersistence: true,
    getLanguageState: boot().language,
    getExperimentsSnapshot: boot().experiments,
    readSettings: { settings: { enabled: false, shortcut: null } },
    bindMainWindow: { mount: null },
    getDesktopNotificationPermission: "denied",
    getMacAppIcons: [],
    getEgressTunnelEnabled: false,
    getEgressTunnelForcedByAdmin: false,
    getWebauthnProxyEnabled: false,
  };
  const windowState = () => ({
    isFullscreen: win.isFullScreen(),
    isMaximized: win.isMaximized(),
    isFocused: win.isFocused(),
  });
  const publish = (name, value) => {
    if (!wc.isDestroyed()) wc.send("dune-rpc:main:e:" + name, value);
  };
  nativeTheme.on("updated", () => publish("theme-changed", boot().theme));
  for (const event of [
    "focus",
    "blur",
    "maximize",
    "unmaximize",
    "enter-full-screen",
    "leave-full-screen",
  ])
    win.on(event, () => publish("window-state-changed", windowState()));
  async function handle(method, a) {
    if (Object.hasOwn(values, method)) return values[method];
    if (
      method.endsWith("ClientPersistence") ||
      method === "listClientPersistenceKeys"
    )
      return s.ui(method, a);
    switch (method) {
      case "pickAvatarFile": {
        const result = await dialog.showOpenDialog(win, {
          title: "Choose an avatar",
          properties: ["openFile"],
          filters: [
            { name: "Images", extensions: ["png", "jpg", "jpeg", "webp"] },
          ],
        });
        if (result.canceled || !result.filePaths.length) return null;
        const file = result.filePaths[0];
        const stat = await fs.promises.stat(file);
        if (!stat.isFile() || stat.size > 8388608)
          throw Error("Choose an image up to 8 MB.");
        const bytes = await fs.promises.readFile(file);
        return { fileName: path.basename(file), dataUrl: imageData(bytes) };
      }
      case "generateAgentAvatarImage": {
        const id = s.get("selected");
        const connection = s.connection(id);
        if (!connection.imageModel) {
          settings("models");
          throw Error(
            "Set an image model in your bot’s model connection first.",
          );
        }
        const { response } = await dialog.showMessageBox(win, {
          type: "question",
          buttons: ["Cancel", "Generate"],
          cancelId: 0,
          defaultId: 0,
          message: "Generate an avatar with " + connection.imageModel + "?",
          detail:
            "Only the description goes to " +
            new URL(connection.base).host +
            ". Your provider may charge for this image.",
        });
        if (response !== 1) throw Error("Image request canceled.");
        const current = s.connection(id);
        if (
          id !== s.get("selected") ||
          current.id !== connection.id ||
          current.base !== connection.base ||
          current.key !== connection.key ||
          current.imageModel !== connection.imageModel
        )
          throw Error("The selected model changed. Try again.");
        const bytes = await generateImage(
          current,
          a.description,
          AbortSignal.timeout(180000),
        );
        return imageData(bytes);
      }
      case "checkForUpdates":
        await updates();
        return values.getUpdateStatus;
      case "getServerPinnedAgents":
        return s.pins();
      case "synthesizeSpeech":
        return synthesize(a.text);
      case "getBotColorInChatEnabled":
        return s.get("accent") !== "neutral";
      case "setBotColorInChatEnabled":
        s.set("accent", a.enabled ? "bot" : "neutral");
        return a.enabled === true;
      // Local conversations do not reserve or upload anything to a cloud computer.
      case "signalBoxIntent":
      case "precaptionStagedAttachment":
      case "preuploadStagedAttachment":
      case "releaseStagedAttachmentPreupload":
        return null;
      case "getThemeState":
        return boot().theme;
      case "getTimeZone":
      case "setTimeZoneOverride": {
        if (method === "setTimeZoneOverride") {
          const zone = a.timeZone?.trim() || null;
          if (zone) new Intl.DateTimeFormat("en-US", { timeZone: zone });
          s.set("time-zone", zone);
        }
        return {
          detectedTimeZone:
            Intl.DateTimeFormat().resolvedOptions().timeZone ?? null,
          overrideTimeZone: s.get("time-zone"),
        };
      }
      case "setThemePreference": {
        if (!["dark", "light", "system"].includes(a.preference))
          throw Error("Unknown theme.");
        s.set("theme", a.preference);
        nativeTheme.themeSource = a.preference;
        publish("theme-changed", boot().theme);
        return boot().theme;
      }
      case "getWindowState":
        return windowState();
      case "resizeWindowWidth": {
        // The details pane uses the amount actually added to restore the
        // window on close, including on a small or secondary display.
        if (
          !Number.isFinite(a.deltaWidth) ||
          win.isFullScreen() ||
          win.isMaximized()
        )
          return 0;
        const bounds = win.getBounds();
        const area = screen.getDisplayMatching(bounds).workArea;
        const width = Math.max(
          win.getMinimumSize()[0],
          Math.min(area.width, bounds.width + Math.round(a.deltaWidth)),
        );
        if (width === bounds.width) return 0;
        const x = Math.max(
          area.x,
          Math.min(bounds.x, area.x + area.width - width),
        );
        win.setBounds({ ...bounds, x, width });
        return win.getBounds().width - bounds.width;
      }
      case "isWindowShown":
        return win.isVisible();
      case "minimizeWindow":
        return win.minimize();
      case "focusWindow":
        return win.focus();
      case "closeWindow":
        return win.close();
      case "toggleMaximizeWindow":
        return win.isMaximized() ? win.unmaximize() : win.maximize();
      case "setViewingAgent":
        return c.select(a.agentId);
      case "stageAttachmentBytes":
        return files.stage(a.filename, a.bytes);
      case "commitStagedAttachments":
        return files.commit(a.paths);
      case "discardStagedAttachment":
        return c.discardAttachment(a.path);
      case "readAttachmentText":
        return files.preview(a.path, "text");
      case "readAttachmentBytes":
        return files.preview(a.path, "bytes", a.maxBytes);
      case "resolveAttachmentMedia":
        return files.preview(a.source, "media");
      case "downloadAttachment": {
        const data = files.preview(a.path, "bytes");
        const { canceled, filePath } = await dialog.showSaveDialog(win, {
          defaultPath: data.resolvedName,
          title: "Save attachment",
        });
        if (canceled || !filePath) return null;
        await fs.promises.writeFile(filePath, data.bytes, { mode: 0o600 });
        return { ok: true };
      }
      case "openExternal": {
        const url = new URL(a.url);
        if (
          !["http:", "https:"].includes(url.protocol) ||
          url.username ||
          url.password
        )
          throw Error("Only web links can be opened.");
        const target = browser.linkTarget();
        const buttons = ["Cancel"];
        let detail = url.href;
        if (target) {
          buttons.push(target.saved ? "Saved browser" : "Temporary browser");
          detail =
            (target.saved
              ? "This chat’s saved browser may use signed-in accounts."
              : "The temporary browser keeps website data until you close it.") +
            "\nChat: " +
            target.name +
            "\n\n" +
            url.href;
        }
        buttons.push("Default browser");
        const { response } = await dialog.showMessageBox(win, {
          message: "Where should this link open?",
          detail,
          buttons,
          cancelId: 0,
          defaultId: 0,
        });
        if (response === 1 && target) await target.visit(url.href);
        if (response === buttons.length - 1) await shell.openExternal(url.href);
        return;
      }
      case "signOut":
      case "startLogin":
        settings();
        return;
    }
    if (
      !/^(get|list|read|report|note|log|expose|setComposing|setUnread|claimEgress|clearLocal|markDeep|pickKind|is|has)/.test(
        method,
      )
    )
      throw Error(
        "This feature requires a service that isn’t connected to Open Bot.",
      );
    return null;
  }
  ipcMain.on("sand:boot-snapshot-sync", (e) => {
    e.returnValue = from(win, e) ? boot() : {};
  });
  ipcMain.on("openbot:pins", (e, ids) => {
    if (!from(win, e) || c.closed) return;
    try {
      s.transaction(() => s.pin(ids));
    } catch {
      toast("Couldn’t save the sidebar order.");
    }
  });
  ipcMain.handle("sand:coordinator-port-request", (e) => {
    if (!from(win, e)) return;
    const { port1, port2 } = new MessageChannelMain();
    c.connect(port1);
    wc.postMessage("sand:coordinator-port", { accountSlot: profile.authId }, [
      port2,
    ]);
  });
  const edges = JSON.parse(
    fs.readFileSync(path.join(dir, "channels.json"), "utf8"),
  );
  for (const [edge, methods] of edges)
    for (const method of methods) {
      ipcMain.handle(
        "dune-rpc:" + edge + ":m:" + method,
        async (e, args = {}) => {
          try {
            if (!from(win, e)) throw Error("Unexpected window.");
            trace?.(method, args);
            const value = await handle(method, args);
            return { ok: true, value: value ?? null };
          } catch (e) {
            trace?.("ipcError", { method, error: e.message });
            toast(e.message);
            return {
              ok: false,
              failure: { code: "edge/handler-failed", detail: e.message },
            };
          }
        },
      );
    }
}
module.exports = { bindShell, isolate, protect, from };
