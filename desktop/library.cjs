"use strict";
const { randomUUID } = require("node:crypto");
const { string } = require("./store.cjs");
const fold = (text) =>
  text
    .normalize("NFC")
    .trim()
    .replace(/\s+/g, " ")
    .toLowerCase()
    .replace(/[.!?]+$/, "");
function safeNote(value, limit = 1200) {
  const text = string(value, limit).trim();
  if (
    /\b(?:password|passcode|api[ _-]?key|access[ _-]?token|private key|recovery phrase|credit card number)\b|(?:^|\s)(?:sk-|ghp_|github_pat_)[a-zA-Z0-9_-]{12,}/i.test(
      text,
    )
  )
    throw Error("Keep credentials out of bot memory and skills.");
  return text;
}
// These are explicit local instructions. Attachments, generated text, quoted
// replies and web excerpts have no path to the mutation dispatcher.
function command(text) {
  const line = text
    .trim()
    .replace(/^(?:please\s+|(?:can|could|would) you\s+)/i, "");
  if (
    /^(?:what (?:do you|did you|have you) (?:remember|learn|save|saved)(?: about me)?|(?:show|list)(?: me)? (?:your |my )?(?:memories|memory)|\/memory)[.?!]*$/i.test(
      line,
    )
  )
    return { kind: "list" };
  if (
    /^(?:forget (?:all(?: (?:your |my )?memories)?|everything(?: about me)?)|clear (?:your |my )?memory)[.!]*$/i.test(
      line,
    )
  )
    return { kind: "clear" };
  const forget = line.match(/^forget(?:\s+(?:about|that))?[:\s]+(.+)$/i);
  if (forget) return { kind: "forget", query: forget[1] };
  const replace = line.match(
    /^(?:change|update|correct)\s+memory\s+#?(\d+)(?:\s+to\s+|:\s*)([\s\S]+)$/i,
  );
  if (replace)
    return { kind: "edit", number: Number(replace[1]), value: replace[2] };
  const add = line.match(
    /^(?:remember(?:\s+that)?|save (?:this )?to memory|from now on|\/remember)[,:\s]+([\s\S]+)$/i,
  );
  if (add) return { kind: "add", value: add[1] };
  if (
    /^(?:what skills (?:do you have|are available)|(?:show|list)(?: me)? (?:your |my )?skills|\/skills)[.?!]*$/i.test(
      line,
    )
  )
    return { kind: "skills" };
  const create = line.match(
    /^(create|save|update|edit)\s+(?:(?:a|the|my)\s+)?skill(?:\s+(?:called|named))?\s+([^:\n]+):\s*([\s\S]+)$/i,
  );
  if (create)
    return {
      kind: "skill",
      edit: /update|edit/i.test(create[1]),
      name: create[2],
      value: create[3],
    };
  const toggle = line.match(
    /^(enable|disable)\s+(?:the\s+)?skill\s+(.+?)\.?$/i,
  );
  if (toggle)
    return {
      kind: "toggle",
      enabled: toggle[1].toLowerCase() === "enable",
      name: toggle[2],
    };
  return null;
}
class Library {
  constructor(store) {
    this.s = store;
    this.db = store.db;
    this.db.exec(
      "CREATE TABLE IF NOT EXISTS notes(id TEXT PRIMARY KEY, bot TEXT NOT NULL REFERENCES bots(id) ON DELETE CASCADE, body TEXT NOT NULL);" +
        "CREATE TABLE IF NOT EXISTS skills(id TEXT PRIMARY KEY, name TEXT NOT NULL, slug TEXT UNIQUE NOT NULL, body TEXT NOT NULL);" +
        "CREATE TABLE IF NOT EXISTS enabled_skills(bot TEXT NOT NULL REFERENCES bots(id) ON DELETE CASCADE, skill TEXT NOT NULL REFERENCES skills(id) ON DELETE CASCADE, PRIMARY KEY(bot,skill));",
    );
  }
  notes(id) {
    return this.db
      .prepare("SELECT id,body FROM notes WHERE bot=? ORDER BY rowid")
      .all(id);
  }
  skills(id) {
    return this.db
      .prepare(
        "SELECT s.id,s.name,s.body, e.bot IS NOT NULL AS enabled FROM skills s LEFT JOIN enabled_skills e ON e.skill=s.id AND e.bot=? ORDER BY s.slug",
      )
      .all(id)
      .map((v) => ({ ...v, enabled: !!v.enabled }));
  }
  snapshot(id) {
    const bot = this.s.bot(id);
    return {
      notes: this.notes(id),
      skills: this.skills(id),
      useMemoryInGroups: bot.useMemoryInGroups === true,
    };
  }
  saveNote(id, value, key) {
    this.s.bot(id);
    const text = safeNote(value);
    const notes = this.notes(id);
    if (key && !notes.some((n) => n.id === key))
      throw Error("This memory no longer exists.");
    if (notes.some((n) => n.id !== key && fold(n.body) === fold(text)))
      return false;
    const total = notes.reduce(
      (sum, n) => sum + (n.id === key ? 0 : n.body.length),
      text.length,
    );
    if ((!key && notes.length >= 60) || total > 12000)
      throw Error("Shorten or forget a memory before adding more.");
    this.db
      .prepare(
        "INSERT INTO notes VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET body=excluded.body WHERE bot=excluded.bot",
      )
      .run(key || randomUUID(), id, text);
    return true;
  }
  removeNote(id, key) {
    if (
      !this.db.prepare("DELETE FROM notes WHERE bot=? AND id=?").run(id, key)
        .changes
    )
      throw Error("This memory no longer exists.");
  }
  saveSkill(id, name, value, key) {
    this.s.bot(id);
    name = string(name, 64).trim().replace(/\s+/g, " ");
    if (!/^[\p{L}\p{N}][\p{L}\p{N} ._'-]*$/u.test(name))
      throw Error("Use a short skill name beginning with a letter or number.");
    const body = safeNote(value, 6000),
      slug = fold(name);
    const all = this.skills(id);
    if (key && !all.some((n) => n.id === key))
      throw Error("This skill no longer exists.");
    if (all.some((n) => fold(n.name) === slug && n.id !== key))
      throw Error(
        "This name is in use. Edit the existing skill or choose another name.",
      );
    if (!key && all.length >= 100)
      throw Error("Remove a skill before adding another.");
    const skill = key || randomUUID();
    this.db
      .prepare(
        "INSERT INTO skills VALUES(?,?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,slug=excluded.slug,body=excluded.body",
      )
      .run(skill, name, slug, body);
    // Editing a shared instruction revokes other bots' prior grants.
    if (key)
      this.db
        .prepare("DELETE FROM enabled_skills WHERE skill=? AND bot<>?")
        .run(skill, id);
    this.enable(id, skill, true);
    return skill;
  }
  enable(id, key, value) {
    this.s.bot(id);
    if (!this.skills(id).some((n) => n.id === key))
      throw Error("Choose a skill from the workspace.");
    if (value === true)
      this.db
        .prepare("INSERT OR IGNORE INTO enabled_skills VALUES(?,?)")
        .run(id, key);
    else
      this.db
        .prepare("DELETE FROM enabled_skills WHERE bot=? AND skill=?")
        .run(id, key);
  }
  modify(id, input) {
    const bot = this.s.bot(id);
    if (bot.isGroup) throw Error("Choose an individual bot first.");
    switch (input.action) {
      case "note":
        return this.saveNote(id, input.text, input.key);
      case "forget":
        return this.removeNote(id, input.key);
      case "groups":
        return this.s.update(id, { useMemoryInGroups: input.value === true });
      case "skill":
        return this.saveSkill(id, input.name, input.text, input.key);
      case "enable":
        return this.enable(id, input.key, input.value);
      case "delete":
        return this.db
          .prepare("DELETE FROM skills WHERE id=?")
          .run(string(input.key, 64));
      default:
        throw Error("Unknown library action.");
    }
  }
  answer(id, action) {
    const { notes, skills } = this.snapshot(id);
    const skill =
      action.name && skills.find((x) => fold(x.name) === fold(action.name));
    switch (action.kind) {
      case "list":
        return notes.length
          ? "Here’s what I remember for this bot.\n\n" +
              notes.map((x, i) => i + 1 + ". " + x.body).join("\n")
          : "I don’t have any saved memories yet.";
      case "add":
        return this.saveNote(id, action.value)
          ? "I’ll remember that for this bot."
          : "I already remember that.";
      case "clear":
        this.db.prepare("DELETE FROM notes WHERE bot=?").run(id);
        return "I cleared this bot’s saved memories. Previous chat messages are still in the transcript.";
      case "edit": {
        const note = notes[action.number - 1];
        if (!note)
          return "Ask what I remember to see the current memory numbers.";
        return this.saveNote(id, action.value, note.id)
          ? "I updated that memory."
          : "That would duplicate another memory. I kept the original.";
      }
      case "forget": {
        const query = fold(action.query);
        const index = query.match(/^(?:memory\s+)?#?(\d+)$/);
        const matches = index
          ? notes.slice(Number(index[1]) - 1, Number(index[1]))
          : notes.filter((n) => query && fold(n.body).includes(query));
        if (matches.length !== 1)
          return "I couldn’t match exactly one memory. Ask what I remember, then say “Forget memory 2” using its number.";
        this.removeNote(id, matches[0].id);
        return "I removed that memory. The original message is still in the chat.";
      }
      case "skills": {
        const names = skills.filter((s) => s.enabled).map((s) => s.name);
        return names.length
          ? "My enabled skills\n\n" + names.map((n) => "• " + n).join("\n")
          : "No skills enabled. Try “Create a skill called Brief: summarize in three bullets.”";
      }
      case "skill":
        if (action.edit && !skill?.enabled)
          return "Enable that skill first or choose one from Memory & skills.";
        this.saveSkill(
          id,
          action.name,
          action.value,
          action.edit ? skill.id : undefined,
        );
        return (
          "Saved “" +
          action.name.trim() +
          "” for this bot. Say “Use " +
          action.name.trim() +
          "” to run it."
        );
      case "toggle":
        if (!skill) return "I couldn’t find that skill. Check Memory & skills.";
        this.enable(id, skill.id, action.enabled);
        return (
          (action.enabled ? "Enabled" : "Disabled") +
          " “" +
          skill.name +
          "” for this bot."
        );
      default:
        throw Error("Unknown command.");
    }
  }
  guidance(agent, group, prompt, skipMemory = false) {
    const parts = [];
    if (!skipMemory && (!group || agent.useMemoryInGroups === true)) {
      const memory = this.notes(agent.id);
      if (memory.length)
        parts.push(
          "Saved preferences for this bot:\n" +
            memory.map((m) => "- " + m.body).join("\n"),
        );
    }
    const query = fold(prompt).replace(
      /^(?:please |can you |could you )?(?:(?:run|use|apply) (?:the )?(?:skill )?|\/(?:skill )?)/,
      "",
    );
    const skill = this.skills(agent.id)
      .filter((x) => x.enabled)
      .sort((a, b) => b.name.length - a.name.length)
      .find((x) => {
        const name = fold(x.name);
        return (
          query === name ||
          (query.startsWith(name) && /^[ ,:\-]/.test(query.slice(name.length)))
        );
      });
    if (skill)
      parts.push(
        "Requested skill “" +
          skill.name +
          "”. Follow these steps for this turn:\n" +
          skill.body,
      );
    return parts.join("\n");
  }
}
module.exports = { Library, command };
