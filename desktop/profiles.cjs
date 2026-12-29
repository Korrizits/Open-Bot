"use strict";
const { randomUUID } = require("node:crypto");
const { string } = require("./store.cjs");

// Keep an explicit list. Copying the entire row would quietly grant new bots
// any permissions or sharing settings we add to the schema in the future.
function duplicate(c, id, requestedName) {
  const s = c.store;
  const copy = s.transaction(() => {
    const source = s.bot(id);
    if (source.isGroup) throw Error("Choose an individual bot to duplicate.");
    let name = requestedName?.trim();
    if (!name) {
      const all = new Set(s.bots().map((b) => b.name.toLowerCase()));
      const base = source.name.slice(0, 160).trim() + " copy";
      name = base;
      for (let i = 2; all.has(name.toLowerCase()); i++) name = base + " " + i;
    }
    const bot = s.create({
      name: string(name, 180),
      description: source.description,
      avatarColor: source.avatarColor,
      avatarShape: source.avatarShape,
    });
    const avatar = s.avatar(id).dataUrl;
    if (avatar) s.setAvatar(bot.id, avatar.split(",")[1]);
    const model = s.get("model:" + id);
    if (model && model !== "unconfigured") s.choose(bot.id, model);
    s.db
      .prepare(
        "INSERT INTO enabled_skills(bot,skill) SELECT ?,skill FROM enabled_skills WHERE bot=?",
      )
      .run(bot.id, id);
    const routines = c.routines.all(id);
    if (routines.length + c.routines.list().length > 100)
      throw Error("Duplicating this bot would exceed 100 routines.");
    const insert = s.db.prepare("INSERT INTO routines VALUES(?,?,?)");
    for (const a of routines) {
      const key = randomUUID();
      const draft = {
        id: key,
        name: a.name,
        prompt: a.prompt,
        trigger: a.trigger,
        schedule: a.schedule,
        triggerDescription: a.triggerDescription,
        isEnabled: false,
        route: s.destinations(bot.id).route,
        provenance: "local",
        createdAt: Date.now(),
        lastRunAt: null,
        nextRunAt: null,
        runs: [],
        filePath: "",
      };
      insert.run(key, bot.id, JSON.stringify(draft));
    }
    return s.update(bot.id, {
      instructions: source.instructions || "",
      speaker: source.speaker || "",
    });
  });
  c.select(copy.id);
  c.publish();
  return copy;
}

function reset(c, id) {
  const s = c.store;
  s.bot(id);
  c.stop(id);
  s.transaction(() => {
    // Keep file cards, without the original question, quoted text, extracted
    // excerpts, rich text, or inline image data used for the old request.
    const attachments = s.db
      .prepare(
        "SELECT body FROM entries WHERE bot=? AND json_array_length(body,'$.attachmentPaths')>0 ORDER BY seq",
      )
      .all(id);
    s.db.prepare("DELETE FROM entries WHERE bot=?").run(id);
    for (const row of attachments) {
      const { timestampMs, attachmentNames, attachmentPaths, attachmentSizes } =
        JSON.parse(row.body);
      s.saveEntry(id, {
        kind: "message",
        id: randomUUID(),
        clientNonce: randomUUID(),
        batchId: randomUUID(),
        role: "user",
        content: "",
        timestampMs,
        attachmentNames,
        attachmentPaths,
        attachmentSizes,
        localOnly: true,
      });
    }
    s.db
      .prepare(
        "DELETE FROM ui WHERE instr(key,?)>0 OR (instr(value,?)>0 AND key<>?)",
      )
      .run(id, id, "sand.client.slice.account.local.ui-agent-refs");
    s.update(id, {
      title: "",
      hasUnread: false,
      unreadCount: 0,
      awaitingUserResponse: null,
      lastActivityAt: Date.now(),
    });
  });
  c.publish();
}
module.exports = { duplicate, reset };
