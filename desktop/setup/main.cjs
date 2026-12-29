"use strict";
const fs = require("node:fs"),
  path = require("node:path");
const {
  app,
  BrowserWindow,
  ipcMain,
  dialog,
  nativeTheme,
  shell,
} = require("electron");
const { isolate, protect, from } = require("../shell.cjs");
const { targetFor } = require("../compatibility.cjs");
const { verifiedCache, writeBridge } = require("../renderer.cjs");
const { prepareCache } = require("./import.cjs");

function promptForCopy(cache, target, invalid) {
  const win = new BrowserWindow({
    title: "Set up Open Bot",
    width: 540,
    height: 610,
    minWidth: 470,
    minHeight: 540,
    show: false,
    autoHideMenuBar: true,
    backgroundColor: nativeTheme.shouldUseDarkColors ? "#151515" : "#ffffff",
    webPreferences: {
      preload: path.join(__dirname, "preload.cjs"),
      sandbox: true,
      nodeIntegration: false,
      contextIsolation: true,
      partition: "openbot-setup",
    },
  });
  protect(win);
  isolate(win.webContents.session, __dirname);
  let operation,
    done = false,
    closing = false;
  const ready = Promise.withResolvers();
  const progress = (value) => {
    if (!win.isDestroyed()) win.webContents.send("setup:progress", value);
  };
  ipcMain.handle("setup:request", async (e, action) => {
    if (!from(win, e) || done) return null;
    if (action === "load")
      return {
        version: target.version,
        size: Math.ceil(target.size / 1000000),
        windows: !!target.payload,
        invalid,
        appVersion: require("../package.json").version,
      };
    if (action === "cancel") {
      operation?.abort();
      return null;
    }
    if (operation) return null;
    if (action === "terms") {
      await shell.openExternal("https://cursor.com/terms-of-service");
      return null;
    }
    if (!["local", "download"].includes(action)) return null;
    operation = new AbortController();
    const signal = AbortSignal.any([
      operation.signal,
      AbortSignal.timeout(600000),
    ]);
    try {
      let source;
      if (action === "local") {
        const result = await dialog.showOpenDialog(win, {
          title: target.payload
            ? "Choose Grok Bot Setup or resources/app.asar"
            : "Choose Grok Bot or its disk image",
          properties: ["openFile"],
          filters: [
            {
              name: "Grok Bot " + target.version,
              extensions: target.payload ? ["exe", "asar"] : ["app", "dmg"],
            },
          ],
        });
        if (result.canceled || !result.filePaths.length)
          return { canceled: true };
        source = result.filePaths[0];
      }
      const preload = await prepareCache({
        target,
        cache,
        source,
        progress,
        signal,
      });
      done = true;
      ready.resolve({ preload, win });
      return { ok: true };
    } catch (error) {
      if (signal.aborted)
        return operation.signal.aborted
          ? { canceled: true }
          : { error: "Setup timed out. Try again or use a local copy." };
      const reason = error.message;
      if (reason.startsWith("Command failed") || error.code)
        return {
          error: target.payload
            ? "Couldn’t read this copy. Check available space and try the matching resources/app.asar file."
            : "Couldn’t verify this copy. Check available space and select the matching app or disk image.",
        };
      return {
        error:
          reason === "fetch failed"
            ? "Couldn’t reach the vendor. Check your connection or use a local copy."
            : reason.slice(0, 180),
      };
    } finally {
      operation = null;
      if (closing && !win.isDestroyed()) win.destroy();
    }
  });
  const reveal = () => {
    if (!win.isDestroyed()) {
      win.show();
      win.focus();
    }
  };
  app.on("second-instance", reveal);
  win.on("close", (e) => {
    if (operation && !done) {
      e.preventDefault();
      closing = true;
      operation.abort();
    }
  });
  win.on("closed", () => {
    ipcMain.removeHandler("setup:request");
    app.off("second-instance", reveal);
    if (!done) ready.resolve(null);
  });
  win.once("ready-to-show", reveal);
  win.loadFile(path.join(__dirname, "index.html")).catch(ready.reject);
  return ready.promise;
}
async function prepareWorkspace(profile) {
  const target = targetFor();
  const root = path.join(profile, "Interfaces");
  fs.mkdirSync(root, { recursive: true, mode: 0o700 });
  const dir = path.join(root, target.platform + "-" + target.version);
  let preload, win;
  try {
    preload = verifiedCache(dir, target);
  } catch {
    const selected = await promptForCopy(dir, target, fs.existsSync(dir));
    if (!selected) return null;
    ({ preload, win } = selected);
  }
  // Generate the privileged shim from reviewed bytes and the installed app's
  // current controls, outside the web-visible directory, for this process only.
  const bridge = fs.mkdtempSync(path.join(root, "session-"));
  app.once("quit", () => fs.rmSync(bridge, { recursive: true, force: true }));
  writeBridge(bridge, preload, {
    version: target.version,
    hash: target.archive,
  });
  return { dir, bridge, win };
}
module.exports = { prepareWorkspace };
