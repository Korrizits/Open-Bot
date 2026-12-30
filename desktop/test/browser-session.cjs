"use strict";
// Run with Node after installing desktop dependencies. Two fresh Electron
// processes use a single disposable profile. No live sites or provider calls.
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const assert = require("node:assert/strict");
const { setTimeout: pause } = require("node:timers/promises");

if (!process.versions.electron) {
  const { execFileSync } = require("node:child_process");
  const env = { ...process.env };
  delete env.ELECTRON_RUN_AS_NODE;
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "bot-session-"));
  try {
    for (const stage of ["save", "restore"]) {
      execFileSync(require("electron"), [__filename, dir, stage], {
        timeout: 60000,
        env,
        stdio: "inherit",
        windowsHide: true,
      });
    }
  } finally {
    fs.rmSync(dir, {
      recursive: true,
      force: true,
      maxRetries: 10,
      retryDelay: 200,
    });
  }
  return;
}
const { app, dialog, BrowserWindow } = require("electron");
const { bindShell } = require("../shell.cjs");
const { Store } = require("../store.cjs");
const { bindBrowser } = require("../browser/main.cjs");
const { taskFor } = require("../browser/tasks.cjs");
const [temp, stage] = process.argv.slice(-2);
app.setPath("userData", temp);
app.setPath("sessionData", temp);
app.on("window-all-closed", () => {});
async function until(fn) {
  for (let i = 0; i < 200; i++) {
    const result = await fn();
    if (result) return result;
    await pause(30);
  }
  throw Error("Timed out waiting for browser state.");
}
async function checkLinks(browser, store, first, second, toggle) {
  const preload = path.join(temp, "preload.js");
  fs.writeFileSync(
    preload,
    `const { contextBridge, ipcRenderer } = require("electron");
    contextBridge.exposeInMainWorld("openLink", () =>
      ipcRenderer.invoke("dune-rpc:main:m:openExternal", {url:"https://example.org/info"}));`,
  );
  fs.writeFileSync(
    path.join(temp, "channels.json"),
    JSON.stringify([["main", ["openExternal"]]]),
  );
  const win = new BrowserWindow({
    show: false,
    webPreferences: { preload, sandbox: true },
  });
  const visited = [];
  const original = first.navigate;
  const other = second.navigate;
  const confirm = dialog.showMessageBox;
  try {
    first.navigate = second.navigate = (url) => visited.push(url);
    bindShell({ win, dir: temp, store, browser, toast() {} });
    await win.loadURL("about:blank");
    const openLink = () =>
      win.webContents.executeJavaScript("window.openLink()");
    let prompt;
    dialog.showMessageBox = async (_, options) => {
      prompt = options;
      store.set("selected", second.id);
      return { response: 1 };
    };
    const changed = await openLink();
    assert.equal(changed.ok, false);
    assert.match(changed.failure.detail, /changed/);
    assert.match(prompt.detail, /signed-in/);
    assert.match(prompt.detail, /Open Bot/);
    assert.match(prompt.buttons[1], /Saved/);
    assert.deepEqual(visited, []);
    store.set("selected", first.id);
    dialog.showMessageBox = confirm;
    assert.equal((await openLink()).ok, true);
    assert.deepEqual(visited, ["https://example.org/info"]);
    // A pending decision must not follow a new profile, even in the same chat.
    let temporary;
    dialog.showMessageBox = async (parent) => {
      if (parent === win) {
        temporary = await toggle(first);
        temporary.navigate = (url) => visited.push(url);
      }
      return { response: 1 };
    };
    assert.equal((await openLink()).ok, false);
    dialog.showMessageBox = async (_, options) => {
      prompt = options;
      return { response: 0 };
    };
    assert.equal((await openLink()).ok, true);
    assert.match(prompt.buttons[1], /Temporary/);
    assert.deepEqual(visited, ["https://example.org/info"]);
    return temporary;
  } finally {
    dialog.showMessageBox = confirm;
    first.navigate = original;
    second.navigate = other;
    win.destroy();
  }
}
async function run() {
  const store = new Store(path.join(temp, "workspace.sqlite"));
  const id = store.get("selected");
  const messages = [];
  const browser = bindBrowser({
    store,
    web: { sandbox: true, contextIsolation: true, nodeIntegration: false },
    toast: (text) => messages.push(text),
  });
  const cookie = {
    url: "https://example.org/",
    name: "fixture",
    value: "one",
    expirationDate: Date.now() / 1000 + 3600,
  };
  const count = async (profile) =>
    (await profile.cookies.get({ name: cookie.name })).length;
  const toggle = async (b) => {
    await b.panel.webContents.executeJavaScript(
      'document.getElementById("session").click()',
    );
    await until(() => b.panel.isDestroyed());
    return until(() => browser.open(b.id));
  };
  try {
    let b = await browser.open(id);
    const label = () =>
      b.panel.webContents.executeJavaScript(
        'document.getElementById("session")?.textContent',
      );
    if (stage === "save") {
      assert.equal(b.content.session.isPersistent(), false);
      await b.content.session.cookies.set(cookie);
      assert.equal(await label(), "Temporary");
      dialog.showMessageBox = async () => ({ response: 0 });
      await b.panel.webContents.executeJavaScript(
        'window.site.request("session")',
      );
      assert.equal(b.panel.isDestroyed(), false);
      dialog.showMessageBox = async () => ({ response: 1 });
      b = await toggle(b);
      const saved = b.content.session;
      assert.equal(saved.isPersistent(), true);
      assert.equal(await label(), "Saved");
      assert.equal(await count(saved), 0);
      await saved.cookies.set(cookie);
      b.panel.destroy();
      b = await until(() => browser.open(id));
      assert.equal(await count(b.content.session), 1);
      return;
    }
    assert.equal(await label(), "Saved");
    const saved = b.content.session;
    assert.equal(await count(saved), 1);
    dialog.showMessageBox = async () => ({ response: 1 });
    const other = store.create().id;
    const second = await toggle(await browser.open(other));
    assert.equal(await count(second.content.session), 0);
    await second.content.session.cookies.set(cookie);
    const signal = new AbortController();
    const task = browser.research({
      id,
      plan: taskFor("Read https://example.org"),
      route: store.destinations(id).route,
      signal: signal.signal,
    });
    await until(() => b.task);
    const denied = await b.panel.webContents.executeJavaScript(
      'window.site.request("session")',
    );
    assert.ok(denied.error);
    signal.abort();
    assert.equal(await task, null);
    b = await checkLinks(browser, store, b, second, toggle);
    assert.equal(b.content.session.isPersistent(), false);
    await until(async () => (await count(saved)) === 0);
    const removed = second.content.session;
    second.panel.destroy();
    assert.equal(await count(removed), 1);
    store.deleteBots([other]);
    browser.prune();
    await until(async () => (await count(removed)) === 0);
    assert.deepEqual(messages, []);
    console.log(
      "Browser profiles preserve isolation, task locks and deletion.",
    );
  } finally {
    browser.close();
    store.close();
  }
}
app
  .whenReady()
  .then(run)
  .then(() => app.exit(0))
  .catch((error) => {
    console.error(error);
    app.exit(1);
  });
