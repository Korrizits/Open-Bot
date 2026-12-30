"use strict";
const { DatabaseSync } = require("node:sqlite");
const { randomUUID, createHash } = require("node:crypto");
const { validate, local } = require("./models.cjs");
const qwen = Object.freeze({
  id: "qwen",
  protocol: "qwen",
  name: "Qwen 2.5 0.5B",
  model: "Qwen2.5-0.5B-Instruct-Q4_K_M",
});

function string(value, limit, empty = false) {
  if (
    typeof value !== "string" ||
    value.includes("\0") ||
    value.length > limit ||
    (!empty && !value.trim())
  )
    throw Error("Missing or invalid text.");
  return value;
}
const decode = (row) => (row ? JSON.parse(row.body) : null);
const sidebarKey = "sand.client.slice.account.local.ui-agent-refs";
class Store {
  constructor(file, vault, { onDevice = true, offline = false } = {}) {
    this.onDevice = onDevice;
    this.offline = !onDevice && offline;
    this.fallback = onDevice ? local.id : "unconfigured";
    this.vault = vault;
    this.db = new DatabaseSync(file);
    this.db.exec(
      "PRAGMA foreign_keys=ON; PRAGMA secure_delete=ON; PRAGMA journal_mode=WAL;" +
        "CREATE TABLE IF NOT EXISTS app(key TEXT PRIMARY KEY,value TEXT);" +
        "CREATE TABLE IF NOT EXISTS ui(key TEXT PRIMARY KEY,value TEXT);" +
        "CREATE TABLE IF NOT EXISTS models(id TEXT PRIMARY KEY, body TEXT NOT NULL,secret BLOB);" +
        "CREATE TABLE IF NOT EXISTS bots(id TEXT PRIMARY KEY, body TEXT NOT NULL);" +
        "CREATE TABLE IF NOT EXISTS avatars(bot TEXT PRIMARY KEY REFERENCES bots(id) ON DELETE CASCADE,bytes BLOB NOT NULL);" +
        "CREATE TABLE IF NOT EXISTS entries(seq INTEGER PRIMARY KEY AUTOINCREMENT,id TEXT UNIQUE,bot TEXT REFERENCES bots(id) ON DELETE CASCADE,nonce TEXT,body TEXT NOT NULL,UNIQUE(bot,nonce));" +
        "CREATE INDEX IF NOT EXISTS conversation ON entries(bot,seq);",
    );
    if (!this.get("initialized")) {
      this.transaction(() => {
        const bot = this.create({ name: "Open Bot" });
        this.set("main", bot.id);
        this.set("selected", bot.id);
        // Removing a provider or upgrading a workspace must never opt it in.
        if (this.offline) this.set("default", qwen.id);
        this.set("initialized", "1");
      });
    }
    // Incomplete generations are local history only. Never silently replay a paid request.
    for (const row of this.db
      .prepare(
        "SELECT body,bot FROM entries WHERE json_extract(body,'$.isStreaming')=1",
      )
      .all()) {
      const entry = decode(row);
      this.saveEntry(row.bot, {
        ...entry,
        isStreaming: false,
        interrupted: true,
        content: (entry.content || "") + "\n\n_Generation interrupted._",
      });
    }
  }
  transaction(fn) {
    this.db.exec("BEGIN IMMEDIATE");
    try {
      const result = fn();
      this.db.exec("COMMIT");
      return result;
    } catch (e) {
      this.db.exec("ROLLBACK");
      throw e;
    }
  }
  close() {
    this.db.close();
  }
  get(key) {
    return (
      this.db.prepare("SELECT value FROM app WHERE key=?").get(key)?.value ??
      null
    );
  }
  set(key, value) {
    this.db.prepare("INSERT OR REPLACE INTO app VALUES(?,?)").run(key, value);
  }
  pins() {
    return JSON.parse(this.get("pins") ?? "[]");
  }
  sidebar(value) {
    if (this.get("pins") === null) return value;
    const state = value ? JSON.parse(value) : { schemaVersion: 1, value: {} };
    state.value.pinnedAgentIds = this.pins();
    state.value.hasJoinedCachedPins = true;
    return JSON.stringify(state);
  }
  pin(ids) {
    if (!Array.isArray(ids) || ids.length > 1000) throw Error("Invalid pins.");
    const known = new Set(this.bots().map((b) => b.id));
    const order = [...new Set(ids.filter((id) => known.has(id)))];
    this.set("pins", JSON.stringify(order));
    const value = this.ui("readClientPersistence", { key: sidebarKey });
    this.ui("writeClientPersistence", {
      key: sidebarKey,
      value: value ?? this.sidebar(null),
    });
  }
  ui(method, { key, value, include = [], exclude = [], prefix = "" }) {
    switch (method) {
      case "readClientPersistence":
        return (
          this.db.prepare("SELECT value FROM ui WHERE key=?").get(key)?.value ??
          null
        );
      case "writeClientPersistence":
        if (key === sidebarKey) value = this.sidebar(value);
        this.db
          .prepare("INSERT OR REPLACE INTO ui VALUES(?,?)")
          .run(string(key, 1024), string(value, 16 * 1024 * 1024, true));
        break;
      case "removeClientPersistence":
        this.db.prepare("DELETE FROM ui WHERE key=?").run(key);
        break;
      case "listClientPersistenceKeys":
        return this.db
          .prepare("SELECT key FROM ui")
          .all()
          .map((r) => r.key)
          .filter((k) => k.startsWith(prefix));
      case "readManyClientPersistence": {
        const entries = {};
        for (const row of this.db.prepare("SELECT * FROM ui").iterate()) {
          // More specific prefixes take precedence, including account-specific exceptions.
          const longest = (parts) =>
            Math.max(
              -1,
              ...parts
                .filter((p) => row.key.startsWith(p))
                .map((p) => p.length),
            );
          if (longest(include) >= 0 && longest(include) >= longest(exclude))
            Object.defineProperty(entries, row.key, {
              value: row.value,
              enumerable: true,
            });
        }
        return entries;
      }
    }
  }
  models() {
    return [
      ...(this.onDevice ? [local] : []),
      ...(this.offline ? [qwen] : []),
      ...this.db
        .prepare(
          "SELECT body,secret IS NOT NULL AS keyed FROM models ORDER BY rowid",
        )
        .all()
        .map((r) => ({ ...decode(r), keyed: !!r.keyed })),
    ];
  }
  secret(input, config) {
    if (input.key) return string(input.key, 8192).trim();
    if (!input.id || input.clearKey) return "";
    const row = this.db
      .prepare("SELECT * FROM models WHERE id=?")
      .get(input.id);
    if (!row?.secret) return "";
    const old = decode(row);
    if (old.base !== config.base || old.protocol !== config.protocol)
      throw Error(
        "For a different endpoint or API format, enter a new key or clear the stored one.",
      );
    return this.vault.decryptString(Buffer.from(row.secret));
  }
  saveModel(input) {
    if (input.id === qwen.id) throw Error("The on-device model is built in.");
    const config = validate(input);
    const id = input.id || randomUUID();
    if (input.id && !this.db.prepare("SELECT 1 FROM models WHERE id=?").get(id))
      throw Error("Model no longer exists.");
    const key = this.secret(input, config);
    if (
      key &&
      (!this.vault.isEncryptionAvailable() ||
        this.vault.getSelectedStorageBackend?.() === "basic_text")
    )
      throw Error("Secure key storage is unavailable.");
    const encrypted = key ? this.vault.encryptString(key) : null;
    this.db
      .prepare(
        "INSERT INTO models VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET body=excluded.body,secret=excluded.secret",
      )
      .run(id, JSON.stringify({ ...config, id }), encrypted);
    return id;
  }
  removeModel(id) {
    if (id === local.id || id === qwen.id)
      throw Error("The on-device model is built in.");
    this.transaction(() => {
      this.db.prepare("DELETE FROM models WHERE id=?").run(id);
      this.db
        .prepare(
          "UPDATE app SET value=? WHERE (key='default' OR key GLOB 'model:*') AND value=?",
        )
        .run(this.fallback, id);
    });
  }
  modelId(bot) {
    return (
      (bot && this.get("model:" + bot)) || this.get("default") || this.fallback
    );
  }
  destinations(id) {
    const bot = this.bot(id);
    const members = bot.isGroup ? bot.memberIds : [id];
    const models = this.models();
    const recipients = members.map((member) => {
      const m = models.find((m) => m.id === this.modelId(member));
      if (!m && !this.onDevice)
        return { member, id: this.fallback, name: "No model selected" };
      if (!m) throw Error("Choose a model in Models.");
      return {
        member,
        id: m.id,
        model: m.model,
        name: m.name,
        base: m.base,
        protocol: m.protocol,
        images: m.images,
      };
    });
    // A changed model, server, membership or image permission needs review
    // before an unattended task can reuse a previous chat.
    const route = createHash("sha256")
      .update(JSON.stringify(recipients.map(({ name, ...rest }) => rest)))
      .digest("hex");
    return {
      route,
      onDevice: recipients.some((r) => r.id === local.id || r.id === qwen.id),
      model: [
        ...new Set(
          recipients.map(
            (r) =>
              r.name +
              (r.base && !new URL(r.base).hostname.endsWith(".openbot.invalid")
                ? " · " + new URL(r.base).hostname
                : ""),
          ),
        ),
      ].join(", "),
    };
  }
  choose(bot, id) {
    if (id && !this.models().some((m) => m.id === id))
      throw Error("Unknown model.");
    if (bot) this.bot(bot);
    this.set(bot ? "model:" + bot : "default", id);
  }
  connection(bot) {
    const id = this.modelId(bot);
    if (this.onDevice && id === local.id) return local;
    if (this.offline && id === qwen.id) return qwen;
    const row = this.db.prepare("SELECT * FROM models WHERE id=?").get(id);
    if (!row) throw Error("Choose a model in Models.");
    const config = decode(row);
    return { ...config, key: this.secret(config, config) };
  }
  bot(id) {
    const bot = decode(
      this.db.prepare("SELECT body FROM bots WHERE id=?").get(string(id, 200)),
    );
    if (!bot) throw Error("This bot no longer exists.");
    return bot;
  }
  bots() {
    return this.db
      .prepare("SELECT body FROM bots ORDER BY rowid")
      .all()
      .map(decode);
  }
  create(data = {}, group = false) {
    const id = randomUUID(),
      now = Date.now();
    const memberIds = group
      ? [
          ...new Set(
            data.memberIds ?? data.memberAgentIds ?? data.agentIds ?? [],
          ),
        ]
      : [];
    if (memberIds.length > 6) throw Error("Groups support up to six bots.");
    for (const member of memberIds)
      if (this.bot(member).isGroup) throw Error("Choose individual bots.");
    const bot = {
      id,
      name: string(data.name?.trim() || (group ? "New group" : "New Bot"), 180),
      description: string(data.description ?? "", 10000, true),
      title: "",
      avatarShape: data.avatarShape || "circle",
      avatarColor:
        data.avatarColor ||
        ["blue", "orange", "green", "purple", "pink"][this.bots().length % 5],
      avatarVersion: null,
      createdAt: now,
      updatedAt: now,
      path: "",
      hasUnread: false,
      unreadCount: 0,
      lastViewedAt: now,
      lastActivityAt: now,
      awaitingUserResponse: null,
      notificationsEnabled: false,
      notifyOnUpdatesEnabled: false,
      isHiddenFromSidebar: false,
      origin: "user",
      purpose: null,
      isGroup: group,
      memberIds,
      isSharedRoom: false,
      sharedRoomId: null,
      conversationPartnerIds: [],
    };
    this.db
      .prepare("INSERT INTO bots VALUES(?,?)")
      .run(id, JSON.stringify(bot));
    return bot;
  }
  update(id, fields) {
    const bot = { ...this.bot(id), ...fields, id, updatedAt: Date.now() };
    this.db
      .prepare("UPDATE bots SET body=? WHERE id=?")
      .run(JSON.stringify(bot), id);
    return bot;
  }
  avatar(id) {
    const version = this.bot(id).avatarVersion;
    const bytes =
      version &&
      this.db.prepare("SELECT bytes FROM avatars WHERE bot=?").get(id)?.bytes;
    return {
      version,
      dataUrl: bytes
        ? "data:image/png;base64," + Buffer.from(bytes).toString("base64")
        : null,
    };
  }
  setAvatar(id, base64) {
    this.bot(id);
    if (base64 == null) {
      this.db.prepare("DELETE FROM avatars WHERE bot=?").run(id);
      return this.update(id, { avatarVersion: null });
    }
    const data = Buffer.from(string(base64, 1024 * 1024), "base64");
    if (
      data.toString("base64") !== base64 ||
      data.length < 45 ||
      data.toString("hex", 0, 16) !== "89504e470d0a1a0a0000000d49484452" ||
      data.readUInt32BE(16) !== data.readUInt32BE(20) ||
      !data.readUInt32BE(16) ||
      data.readUInt32BE(16) > 512 ||
      data.toString("hex", data.length - 8) !== "49454e44ae426082"
    )
      throw Error("Choose a square PNG avatar up to 512 pixels.");
    this.db
      .prepare(
        "INSERT INTO avatars VALUES(?,?) ON CONFLICT(bot) DO UPDATE SET bytes=excluded.bytes",
      )
      .run(id, data);
    return this.update(id, {
      avatarVersion: Math.max(
        (this.bot(id).avatarVersion || 0) + 1,
        Date.now(),
      ),
    });
  }
  deleteBots(ids) {
    this.transaction(() => {
      // Remove the pin before clearing cached rows for this conversation.
      // Otherwise deleting one pinned bot can erase unrelated preferences.
      if (this.get("pins") !== null)
        this.pin(this.pins().filter((id) => !ids.includes(id)));
      for (const id of ids) {
        this.bot(id);
        this.db.prepare("DELETE FROM bots WHERE id=?").run(id);
        this.db.prepare("DELETE FROM app WHERE key=?").run("model:" + id);
        this.db
          .prepare("DELETE FROM ui WHERE instr(key,?)>0 OR instr(value,?)>0")
          .run(id, id);
      }
      for (const bot of this.bots())
        if (bot.memberIds.some((id) => ids.includes(id)))
          this.update(bot.id, {
            memberIds: bot.memberIds.filter((id) => !ids.includes(id)),
          });
      const fallback = this.bots()[0]?.id ?? null;
      for (const key of ["selected", "main"])
        if (ids.includes(this.get(key))) this.set(key, fallback);
    });
  }
  saveEntry(bot, entry) {
    this.db
      .prepare(
        "INSERT INTO entries(id,bot,nonce,body) VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET body=excluded.body WHERE bot=excluded.bot",
      )
      .run(entry.id, bot, entry.clientNonce ?? null, JSON.stringify(entry));
  }
  echo(id, nonce) {
    return decode(
      this.db
        .prepare("SELECT body FROM entries WHERE bot=? AND nonce=?")
        .get(id, nonce),
    );
  }
  entry(bot, key) {
    return decode(
      this.db
        .prepare("SELECT body FROM entries WHERE bot=? AND id=?")
        .get(string(bot, 200), string(key, 256)),
    );
  }
  exportChat(id) {
    const bot = this.bot(id);
    const lines = [bot.name, ""];
    const rows = this.db.prepare(
      "SELECT body FROM entries WHERE bot=? ORDER BY seq",
    );
    for (const row of rows.iterate(id)) {
      const m = decode(row);
      const author = m.role === "user" ? "You" : m.senderName || bot.name;
      lines.push(author + " · " + new Date(m.timestampMs).toISOString());
      for (const name of m.attachmentNames ?? []) lines.push("[File] " + name);
      lines.push(m.content, "");
    }
    return lines.join("\n");
  }
  page({ id, beforeSeq = Number.MAX_SAFE_INTEGER, limit = 500 }) {
    this.bot(id);
    const count = Math.max(
      1,
      Math.min(500, Number.isInteger(limit) ? limit : 100),
    );
    const rows = this.db
      .prepare(
        "SELECT body,seq FROM entries WHERE bot=? AND seq<? ORDER BY seq DESC LIMIT ?",
      )
      .all(id, beforeSeq, count + 1);
    const hasMore = rows.length > count;
    if (hasMore) rows.pop();
    rows.reverse();
    return {
      entries: rows.map(decode),
      nextBeforeSeq: hasMore ? rows[0].seq : null,
    };
  }
}
module.exports = { Store, string };
