"use strict";
// Run with Node. The parent removes the profile after Electron releases its files.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const { setTimeout: pause } = require("node:timers/promises");
const { presets, validate } = require("../models.cjs");
const { Store } = require("../store.cjs");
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
  const store = new Store(":memory:", null, { onDevice: false, offline: true });
  let picked;
  let accounts = {},
    canceled = false,
    accountSave;
  ipcMain.handle("models:request", (_, action, input) => {
    if (action === "load") return { state, presets, accounts };
    if (action === "login") {
      assert.equal(input.account, "codex");
      return { pending: true, code: "TEST-1234" };
    }
    if (action === "loginCancel") {
      canceled = true;
      return {};
    }
    if (action === "loginStatus") return { ids: ["model-a", "model-b"] };
    if (action === "list") {
      assert.equal(input.provider, "account");
      return { ids: ["model-a", "model-b", "model-c"] };
    }
    if (action === "pick") {
      picked = input;
      store.choose(input.botId, input.id);
      state.override = store.get("model:" + state.selected);
      return { state };
    }
    assert.equal(action, "save");
    if (input.provider === "account") accountSave = input;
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
    Object.assign(state, {
      models: store.models(),
      modelId: store.modelId(),
      defaultId: store.modelId(),
      selected: store.get("selected"),
      bot: "Open Bot",
    });
    await win.loadFile(path.resolve(__dirname, "../settings/index.html"));
    await until('!document.getElementById("device").hidden');
    assert.match(
      await evaluate('document.getElementById("device").innerText'),
      /Qwen 2\.5 0\.5B/,
    );
    assert.equal(
      await evaluate(
        '["editor","test","remove","notice"].every(id=>document.getElementById(id).hidden)',
      ),
      true,
    );
    assert.deepEqual(
      await evaluate(
        'Array.from(document.getElementById("scope").options,o=>o.value)',
      ),
      ["bot", "default"],
    );
    await evaluate(
      'document.getElementById("scope").value="bot";document.getElementById("save").click()',
    );
    await until(
      'document.getElementById("status").textContent==="Selected for Open Bot."',
    );
    assert.deepEqual(picked, {
      id: "qwen",
      scope: "bot",
      botId: state.selected,
    });
    assert.equal(store.connection(state.selected).id, "qwen");
    state.defaultId = "unconfigured";
    state.override = null;
    win.webContents.send("models:state", state);
    await until(
      'document.querySelector("#list small").textContent==="On-device"',
    );
    console.log(
      "Verified offline model selection with no API form or credentials.",
    );
    accounts = { codex: "ChatGPT", claude: "Claude" };
    await win.loadFile(path.resolve(__dirname, "../settings/index.html"));
    await until('!$("connections").hidden');
    assert.equal(
      await evaluate('$("editor").hidden && !$("connections").hidden'),
      true,
    );
    const login = 'document.querySelector("#providers button").click()';
    await evaluate(login);
    await until('$("loginCode").textContent === "TEST-1234"');
    await evaluate('$("cancelLogin").click()');
    await until('!$("connections").hidden');
    assert.ok(canceled);
    assert.equal(await evaluate('$("loginCode").textContent'), "");
    await evaluate(login);
    await until('!$("account").hidden');
    assert.equal(await evaluate('$("accountModel").value'), "model-a");
    await evaluate('$("accountModel").value = "model-b"; $("save").click()');
    await until('!$("remove").hidden');
    assert.equal(accountSave.model, "model-b");
    assert.equal(accountSave.base, "https://codex.openbot.invalid/v1");
    assert.equal("key" in accountSave, false);
    await evaluate('$("accountRefresh").click()');
    await until('$("accountModel").options.length === 3');
    assert.equal(await evaluate('$("accountModel").value'), "model-b");
    assert.equal(
      await evaluate('$("editor").hidden && !$("reconnect").hidden'),
      true,
    );
    await evaluate('$("new").click(); $("manual").click()');
    assert.equal(
      await evaluate('!$("editor").hidden && $("key").value === ""'),
      true,
    );
    console.log(
      "Verified sign-in, cancellation, model selection, account editing and manual setup.",
    );
  } finally {
    store.close();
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
