"use strict";
const { BrowserWindow, ipcMain, nativeTheme } = require("electron");
const { randomUUID } = require("node:crypto");
const { spawn, execFile } = require("node:child_process");
const runHelper = require("node:util").promisify(execFile);
const { createInterface } = require("node:readline");
const path = require("node:path");
const { protect, isolate, from } = require("../shell.cjs");
const { string } = require("../store.cjs");

function bindVoice({ win, assets, web, coordinator, store, send, toast }) {
  const windows = process.platform === "win32";
  const executable = path.join(assets, windows ? "Voice.exe" : "Voice");
  const env = windows
    ? {
        SystemRoot: process.env.SystemRoot,
        windir: process.env.windir,
        TEMP: process.env.TEMP,
        TMP: process.env.TMP,
        LOCALAPPDATA: process.env.LOCALAPPDATA,
        APPDATA: process.env.APPDATA,
        USERPROFILE: process.env.USERPROFILE,
      }
    : {};
  let session;
  // The player prefetches adjacent passages. Serialize work so a long answer
  // cannot spawn a process per passage all at once.
  let pending = 0,
    queue = Promise.resolve(),
    rendering;
  async function synthesize(text) {
    const id = store.get("selected");
    const payload = JSON.stringify({
      text: string(text, 8000),
      voice: store.bot(id).speaker || "",
    });
    if (pending >= 12) throw Error("Wait for speech to finish loading.");
    pending++;
    const next = queue.then(async () => {
      try {
        if (coordinator.closed || store.get("selected") !== id) throw Error();
        const job = runHelper(executable, ["--render"], {
          encoding: "buffer",
          timeout: 45000,
          env,
          windowsHide: true,
          maxBuffer: 16 * 1024 * 1024,
        });
        rendering = job.child;
        rendering.stdin.on("error", () => {});
        rendering.stdin.end(payload);
        const { stdout } = await job;
        if (
          stdout.length <= 44 ||
          stdout.toString("ascii", 0, 4) !== "RIFF" ||
          stdout.toString("ascii", 8, 12) !== "WAVE"
        )
          throw Error();
        return {
          audioBase64: stdout.toString("base64"),
          mimeType: "audio/wav",
        };
      } catch {
        throw Error("Couldn’t read the message. Try another system voice.");
      } finally {
        rendering = null;
        pending--;
      }
    });
    queue = next.then(
      () => {},
      () => {},
    );
    return next;
  }
  const target = () => {
    const id = store.get("selected");
    const bot = store.bot(id);
    return { id, name: bot.name, ...store.destinations(id) };
  };
  function broadcast(s, event) {
    if (session === s && !s.panel.isDestroyed())
      s.panel.webContents.send("voice:event", event);
  }
  function stopAudio(s) {
    const proc = s.child;
    s.child = null;
    clearTimeout(s.timer);
    if (proc && proc.exitCode === null) proc.kill();
  }
  function run(s, mode, text = "") {
    stopAudio(s);
    const proc = spawn(executable, [mode], {
      stdio: ["pipe", "pipe", "ignore"],
      env,
      windowsHide: true,
    });
    s.child = proc;
    const fail = () => {
      if (s.child !== proc) return;
      stopAudio(s);
      broadcast(s, {
        state: "error",
        text: "Voice stopped. Check microphone and Speech Recognition access in system settings, or type a message.",
      });
    };
    s.timer = setTimeout(fail, mode === "--listen" ? 120000 : 300000);
    proc.once("error", fail);
    proc.once("close", fail);
    proc.stdin.on("error", () => {});
    proc.stdin.end(
      mode === "--speak"
        ? JSON.stringify({ text: text.slice(0, 6000), voice: s.voice })
        : "",
    );
    createInterface({ input: proc.stdout }).on("line", (line) => {
      if (s.child !== proc) return;
      try {
        const event = JSON.parse(line);
        broadcast(s, event);
        if (["error", "finished", "result"].includes(event.state)) stopAudio(s);
      } catch {
        fail();
      }
    });
  }
  function open(mode) {
    if (session) {
      session.panel.show();
      return;
    }
    if (!store.get("selected")) {
      toast("Choose a bot first.");
      return;
    }
    const saved = target();
    const panel = new BrowserWindow({
      parent: win,
      modal: true,
      show: false,
      width: 470,
      height: 520,
      resizable: false,
      minimizable: false,
      maximizable: false,
      fullscreenable: false,
      titleBarStyle: windows ? "default" : "hiddenInset",
      autoHideMenuBar: windows,
      trafficLightPosition: { x: 16, y: 17 },
      title: mode === "chat" ? "Voice chat" : "Voice input",
      backgroundColor: nativeTheme.shouldUseDarkColors ? "#191919" : "#fafafa",
      webPreferences: {
        ...web,
        partition: "voice",
        preload: path.join(__dirname, "preload.cjs"),
      },
    });
    protect(panel);
    isolate(panel.webContents.session, __dirname);
    const s = {
      ...saved,
      panel,
      mode,
      voice: store.bot(saved.id).speaker || "",
    };
    session = s;
    panel.on("closed", () => {
      stopAudio(s);
      if (s.job && coordinator.active.get(s.id) === s.job)
        coordinator.stop(s.id);
      if (session === s) session = null;
      if (
        s.draft &&
        !win.isDestroyed() &&
        !coordinator.closed &&
        store.get("selected") === s.id
      )
        send("openbot:dictation", s.draft);
    });
    panel.webContents.on("did-start-loading", () => stopAudio(s));
    panel.once("ready-to-show", () => panel.show());
    panel.loadFile(path.join(__dirname, "index.html"));
  }
  ipcMain.on("openbot:voice", (e, mode) => {
    if (from(win, e) && (mode === "input" || mode === "chat")) open(mode);
  });
  ipcMain.handle("voice:request", async (e, action, data = {}) => {
    const s = session;
    if (!s || !from(s.panel, e)) return { error: "Unexpected window." };
    try {
      if (action === "load")
        return { name: s.name, model: s.model, mode: s.mode };
      if (action === "voices" && s.mode === "chat") {
        const { stdout } = await runHelper(executable, ["--voices"], {
          timeout: 15000,
          env,
          windowsHide: true,
        });
        s.choices = JSON.parse(stdout);
        return { voices: s.choices, selected: s.voice };
      }
      if (action === "select" && s.mode === "chat") {
        if (data.id !== "" && !s.choices?.some((v) => v.id === data.id))
          throw Error("Choose an installed voice.");
        store.update(s.id, { speaker: data.id });
        s.voice = data.id;
        return {};
      }
      if (action === "stop") {
        stopAudio(s);
        if (s.job && coordinator.active.get(s.id) === s.job)
          coordinator.stop(s.id);
        return {};
      }
      if (action === "listen") {
        if (s.job) throw Error("Wait for this reply first.");
        run(s, "--listen");
        return {};
      }
      stopAudio(s);
      if (target().route !== s.route)
        throw Error("Your bot or model changed. Reopen voice to continue.");
      if (action === "draft") {
        s.draft = string(data.text, 12000).trim();
        s.panel.close();
        return {};
      }
      if (action !== "send" || s.mode !== "chat")
        throw Error("Unsupported action.");
      const prompt = string(data.text, 12000).trim();
      if (s.job) throw Error("There is already a reply in progress.");
      coordinator.send(
        { agentId: s.id, clientNonce: randomUUID(), prompt },
        { direct: true },
      );
      const job = coordinator.active.get(s.id);
      if (!job) {
        const answer = store
          .page({ id: s.id, limit: 1 })
          .entries.at(-1)?.content;
        if (data.speak === true && answer) run(s, "--speak", answer);
        return { answer };
      }
      s.job = job;
      await job.done;
      s.job = null;
      if (session !== s || coordinator.closed || job.abort.signal.aborted)
        return { stopped: true };
      if (job.failed)
        throw Error(
          job.current?.content ||
            "The model could not finish. See the chat for details.",
        );
      const answer = store
        .page({ id: s.id, limit: job.agents.length })
        .entries.filter((m) => m.role === "assistant")
        .map((m) => m.content)
        .join("\n\n");
      if (data.speak === true && answer) run(s, "--speak", answer);
      return { answer };
    } catch (error) {
      return { error: error.message };
    }
  });
  return {
    close: () => {
      session?.panel.close();
      rendering?.kill();
    },
    open,
    synthesize,
  };
}
module.exports = { bindVoice };
