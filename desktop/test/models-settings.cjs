"use strict";
// Run with Node. The parent removes the profile after Electron releases its files.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const { setTimeout: pause } = require("node:timers/promises");
const { presets, validate } = require("../models.cjs");
if (!process.versions.electron) {
  const profile = fs.mkdtempSync(path.join(os.tmpdir(), "bot-models-"));
  try {
    const env = { ...process.env };
    delete env.ELECTRON_RUN_AS_NODE;
    require("node:child_process").execFileSync(
      require("electron"),
      [__filename, profile],
      { env, stdio: "inherit", timeout: 30000 },
    );
  } finally {
    fs.rmSync(profile, {
      recursive: true,
      force: true,
      maxRetries: 10,
      retryDelay: 100,
    });
  }
  return;
}
const { app, BrowserWindow, ipcMain } = require("electron");
const root = process.argv[2];
app.setPath("userData", root);
app.setPath("sessionData", root);
app.on("window-all-closed", () => {});
async function run() {
  const win = new BrowserWindow({
    show: false,
    webPreferences: {
      sandbox: true,
      contextIsolation: true,
      nodeIntegration: false,
      preload: path.resolve(__dirname, "../settings/preload.cjs"),
    },
  });
  const state = { models: [], windows: true };
  ipcMain.handle("models:request", (_, action, input) => {
    if (action === "load") return { state, presets };
    assert.equal(action, "save");
    const saved = { ...validate(input), id: "test" };
    state.models = [saved];
    return { state, id: saved.id };
  });
  const evaluate = (script) => win.webContents.executeJavaScript(script);
  async function until(script) {
    for (let i = 0; i < 100; i++) {
      if (await evaluate(script)) return;
      await pause(30);
    }
    throw Error("Timed out waiting for " + script);
  }
  try {
    await win.loadFile(path.resolve(__dirname, "../settings/index.html"));
    await until('document.getElementById("provider").options.length');
    assert.deepEqual(
      await evaluate(`
    (()=>{const pick=id=>document.getElementById(id);
      const choose=k=>{pick("provider").value=k;pick("provider").dispatchEvent(new Event("change",{bubbles:true}));};
      choose("gemini");
      return [pick("protocol").value,pick("base").value,pick("discover").hidden];
    })()`),
      ["gemini", "https://generativelanguage.googleapis.com/v1beta", false],
    );
    assert.deepEqual(
      await evaluate(`
    (()=>{const pick=id=>document.getElementById(id);
      pick("provider").value="azure";
      pick("provider").dispatchEvent(new Event("change",{bubbles:true}));
      const location=pick("location");
      const update=value=>{location.value=value;location.dispatchEvent(new Event("input",{bubbles:true}));};
      pick("key").value="old";
      update("demo.bad");
      const invalid=!location.checkValidity();
      update("demo");
      pick("model").value="test";
      pick("save").click();
      return [invalid,pick("base").value,pick("key").value,pick("discover").hidden];
    })()`),
      [true, "https://demo.openai.azure.com/openai/v1", "", true],
    );
    await until(
      'document.getElementById("heading").textContent==="Edit model"',
    );
    assert.equal(state.models[0].provider, "azure");
    assert.equal(
      await evaluate('document.getElementById("location").value'),
      "demo",
    );
    console.log(
      "Verified native Gemini selection, regional validation, credential reset and saved model editing.",
    );
  } finally {
    win.destroy();
  }
}
app
  .whenReady()
  .then(run)
  .then(
    () => app.exit(0),
    (err) => {
      console.error(err);
      app.exit(1);
    },
  );
