"use strict";
const fs = require("node:fs"),
  path = require("node:path"),
  net = require("node:net");
const { spawn } = require("node:child_process");
const { randomUUID, randomBytes } = require("node:crypto");
const { setTimeout: delay } = require("node:timers/promises");
const labels = {
  codex: "ChatGPT",
  claude: "Claude",
  antigravity: "Google Antigravity",
  kimi: "Kimi",
  xai: "Grok",
};
function accountFor(base) {
  const id = Object.keys(labels).find(
    (k) => base === "https://" + k + ".openbot.invalid/v1",
  );
  if (!id) throw Error("Choose a supported account.");
  return id;
}
function port() {
  return new Promise((resolve, reject) => {
    const socket = net.createServer();
    socket.once("error", reject);
    socket.listen(0, "127.0.0.1", () => {
      const p = socket.address().port;
      socket.close(() => resolve(p));
    });
  });
}
class Accounts {
  constructor(profile, exe) {
    this.root = path.join(profile, "accounts");
    this.exe = exe;
    this.labels = fs.existsSync(exe) ? labels : {};
    this.active = new Map();
    this.children = new Set();
  }
  create(id, uuid = randomUUID()) {
    if (!Object.hasOwn(this.labels, id) || !/^[0-9a-f-]{36}$/.test(uuid))
      throw Error("Please sign in again.");
    const dir = path.join(this.root, id, uuid);
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
    return { id, uuid, dir, config: path.join(dir, "config.yaml") };
  }
  async launch(s, login) {
    const p = await port();
    if (s.stopped) throw Error("Canceled.");
    const key = randomBytes(32).toString("hex");
    const config = {
      "config-version": 8,
      server: { host: "127.0.0.1", port: p, "server-id": randomUUID() },
      access: { "api-keys": [key] },
      oauth: { "auth-dir": path.join(s.dir, "auth") },
      management: {
        "allow-remote": false,
        "secret-key": "",
        "disable-control-panel": true,
      },
      plugins: { enabled: false },
      observability: {
        logs: { "error-logs-max-files": 0, "request-log": false },
      },
    };
    fs.writeFileSync(s.config, JSON.stringify(config), { mode: 0o600 });
    const args = ["-config", s.config, "-local-model"];
    if (login) args.push("-" + s.id + "-login");
    // Keep other installations' remote credential stores and management
    // settings out of the desktop app's private, per-provider session.
    const env = Object.fromEntries(
      Object.entries(process.env).filter(([name]) =>
        /^(PATH|HOME|USERPROFILE|APPDATA|LOCALAPPDATA|SYSTEMROOT|WINDIR|COMSPEC|TEMP|TMP|TMPDIR|LANG|LC_ALL|USER|USERNAME|PATHEXT|HTTPS?_PROXY|NO_PROXY)$/i.test(
          name,
        ),
      ),
    );
    const child = spawn(this.exe, args, {
      env,
      cwd: s.dir,
      windowsHide: true,
      stdio: login ? ["pipe", "pipe", "pipe"] : "ignore",
    });
    this.children.add(child);
    s.child = child;
    child.on("error", () => {
      s.failed = true;
    });
    child.once("close", () => {
      this.children.delete(child);
      if (s.child === child) {
        s.child = null;
        s.ready = null;
      }
    });
    return { base: "http://127.0.0.1:" + p + "/v1", key, child };
  }
  async start(s) {
    if (s.ready) return s.ready;
    s.ready = (async () => {
      const { base, key, child } = await this.launch(s, false);
      for (
        let i = 0;
        i < 100 && !s.stopped && !s.failed && s.child === child;
        i++
      ) {
        try {
          const r = await fetch(base + "/models", {
            headers: { Authorization: "Bearer " + key },
            redirect: "error",
            signal: AbortSignal.timeout(600),
          });
          await r.body?.cancel();
          if (r.ok && s.child === child && !s.stopped) return { base, key };
        } catch {}
        await delay(100);
      }
      child.kill();
      throw Error(
        "Could not start the built-in connection. Try signing in again.",
      );
    })();
    try {
      return await s.ready;
    } catch (e) {
      s.ready = null;
      throw e;
    }
  }
  async connect(base) {
    const id = accountFor(base);
    if (!this.active.has(id)) {
      try {
        const uuid = fs.readFileSync(
          path.join(this.root, id, "current"),
          "utf8",
        );
        this.active.set(id, this.create(id, uuid));
      } catch {
        throw Error("Open Models and sign in again.");
      }
    }
    return this.start(this.active.get(id));
  }
  stop(s) {
    if (!s) return;
    s.stopped = true;
    clearTimeout(s.timer);
    s.child?.kill();
  }
  discard(s) {
    this.stop(s);
    const remove = () =>
      fs.rm(s.dir, { recursive: true, force: true, maxRetries: 5 }, () => {});
    if (s.child) s.child.once("close", remove);
    else remove();
  }
  cancel() {
    if (this.pending) this.discard(this.pending);
    this.pending = null;
  }
  async login(id) {
    if (!Object.hasOwn(this.labels, id))
      throw Error("Choose a supported account.");
    this.cancel();
    const s = (this.pending = this.create(id));
    s.timer = setTimeout(() => this.cancel(), 300000);
    try {
      const { child } = await this.launch(s, true);
      let buffer = "";
      const read = (chunk) => {
        buffer = (buffer + chunk).slice(-4096);
        const match = buffer.match(
          /(?:User code:|Then enter this code:)\s*([A-Z0-9-]{4,32})\s/i,
        );
        if (match) s.code = match[1];
      };
      child.stdout.on("data", read);
      child.stderr.on("data", read);
      child.once("close", (code) => {
        if (s.stopped) return;
        if (code !== 0) {
          s.failed = true;
          return;
        }
        this.complete(s).catch(() => {
          s.failed = true;
        });
      });
      return { pending: true };
    } catch {
      if (this.pending === s) this.cancel();
      throw Error("Could not open sign-in. Try again.");
    }
  }
  async complete(s) {
    const connection = await this.start(s);
    // The listener can be ready slightly before the account catalog.
    for (let attempt = 0; !s.stopped && s === this.pending; attempt++) {
      try {
        const ids = await require("./models.cjs").listModels({
          ...connection,
          protocol: "chat",
        });
        if (s.stopped || s !== this.pending) return;
        clearTimeout(s.timer);
        s.ids = ids;
        return;
      } catch (error) {
        if (attempt >= 5) throw error;
        await delay(500);
      }
    }
  }
  commit(base, model) {
    const id = accountFor(base);
    const s = this.pending;
    if (!s || s.id !== id) return;
    if (!s.ids?.includes(model))
      throw Error("Choose a model from this account.");
    const file = path.join(this.root, s.id, "current");
    const old =
      this.active.get(id) ||
      (fs.existsSync(file)
        ? this.create(id, fs.readFileSync(file, "utf8"))
        : null);
    fs.writeFileSync(file + ".tmp", s.uuid, { mode: 0o600 });
    fs.renameSync(file + ".tmp", file);
    this.active.set(s.id, s);
    if (old) this.discard(old);
    this.pending = null;
  }
  status(id) {
    if (this.pending?.id === id) {
      if (this.pending.ids) return { ids: this.pending.ids };
      if (!this.pending.failed)
        return { pending: true, code: this.pending.code };
      this.cancel();
    }
    throw Error("Sign-in did not finish. Check your browser and try again.");
  }
  forget(base) {
    const id = accountFor(base);
    const file = path.join(this.root, id, "current");
    if (this.pending?.id === id) this.cancel();
    if (!fs.existsSync(file)) return;
    const s =
      this.active.get(id) || this.create(id, fs.readFileSync(file, "utf8"));
    fs.unlinkSync(file);
    this.active.delete(id);
    this.discard(s);
  }
  close() {
    this.cancel();
    for (const s of this.active.values()) this.stop(s);
    for (const child of this.children) child.kill();
  }
}
module.exports = { Accounts, accountFor };
