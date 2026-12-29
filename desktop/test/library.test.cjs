"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const { randomUUID } = require("node:crypto");
const fs = require("node:fs"),
  path = require("node:path"),
  os = require("node:os");
const { Store } = require("../store.cjs");
const { Coordinator } = require("../coordinator.cjs");
const { command } = require("../library.cjs");
function workspace(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "bot-library-"));
  const filename = path.join(dir, "memory.sqlite");
  const calls = [];
  const s = new Store(filename),
    c = new Coordinator(s, {
      infer: async (_, data) => {
        calls.push(data);
        return "OK";
      },
    });
  const id = s.get("main"),
    other = s.create({ name: "Beta" }).id;
  t.after(() => {
    c.close();
    s.close();
    fs.rmSync(dir, { recursive: true, force: true });
  });
  async function chat(text, agentId = id, options = {}) {
    c.call("sendPrompt", {
      agentId,
      prompt: text,
      clientNonce: randomUUID(),
      ...options,
    });
    await c.active.get(agentId)?.done;
    return s.page({ id: agentId, limit: 1 }).entries.at(-1);
  }
  return { c, s, id, other, filename, calls, chat };
}
test("plain chat memory persists, edits by number, and stops being included after forgetting", async (t) => {
  const { chat, id, calls, c, filename } = workspace(t);
  await chat("Remember that I'm out every Friday.");
  await chat("Remember: I'm out every Friday");
  assert.equal(c.library.notes(id).length, 1);
  assert.match(
    (await chat("What do you remember about me?")).content,
    /Friday/,
  );
  assert.equal(calls.length, 0);
  await chat("Update memory 1: I'm out on Mondays");
  await chat("Plan meetings");
  assert.match(calls[0].instructions, /Mondays/);
  assert.deepEqual(calls[0].messages, [
    { role: "user", content: "Plan meetings" },
  ]);
  const recovered = new Store(filename),
    c2 = new Coordinator(recovered);
  try {
    assert.equal(c2.library.notes(id)[0].body, "I'm out on Mondays");
  } finally {
    c2.close();
    recovered.close();
  }
  await chat("Forget about Mondays");
  await chat("Plan meetings again");
  assert.doesNotMatch(JSON.stringify(calls.at(-1)), /Monday|Friday/);
  assert.ok(c.rows().every((r) => !Object.hasOwn(r, "notes")));
});
test("personal memory is isolated per bot and only used for its own replies with group consent", async (t) => {
  const { c, s, id, other, chat, calls } = workspace(t);
  await chat("Remember that I like saffron.");
  const room = s.create({ memberIds: [id, other] }, true).id;
  await chat("Plan a menu", other);
  await chat("Plan", room);
  assert.doesNotMatch(JSON.stringify(calls), /saffron/);
  c.library.modify(id, { action: "groups", value: true });
  await chat("Plan again", room);
  assert.match(calls.at(-2).instructions, /saffron/);
  assert.doesNotMatch(calls.at(-1).instructions, /saffron/);
  assert.throws(() => c.library.removeNote(other, c.library.notes(id)[0].id));
  c.call("deleteAgents", { ids: [id] });
  assert.equal(c.library.notes(id).length, 0);
});
test("memory commands are confined to direct text, never generated, quoted, or scheduled content", async (t) => {
  const { chat, c, id, calls } = workspace(t);
  const original = await chat("Say remember this");
  await chat("Remember the secret plan", id, { replyToId: original.id });
  c.send({
    agentId: id,
    prompt: "Remember: from job",
    clientNonce: randomUUID(),
  });
  await c.active.get(id).done;
  assert.equal(c.library.notes(id).length, 0);
  assert.equal(calls.length, 3);
  await assert.rejects(chat("Remember my password is a secret"), /credentials/);
  assert.equal(c.library.notes(id).length, 0);
  assert.equal(calls.length, 3);
  assert.equal(command("What does remember mean?"), null);
});
test("skills are invoked by name per bot, disabled for peers on update, and never replayed as history", async (t) => {
  const { chat, id, c, other, calls } = workspace(t);
  await chat("Create a skill called Brief: Count the open tickets");
  assert.match((await chat("List skills")).content, /Brief/);
  await chat("Use Brief for my project");
  assert.match(calls.at(-1).instructions, /Count the open tickets/);
  await chat("Use Brief for my project", other);
  assert.doesNotMatch(calls.at(-1).instructions, /Count the open tickets/);
  await chat("Enable skill Brief", other);
  await chat("/brief now", other);
  assert.match(calls.at(-1).instructions, /Count the open tickets/);
  await chat("Update skill Brief: Review the milestones");
  await chat("Use Briefly in a sentence");
  assert.doesNotMatch(
    JSON.stringify(calls.at(-1)),
    /Count the open tickets|Review the milestones/,
  );
  assert.equal(c.library.skills(other)[0].enabled, false);
  await chat("Use Brief");
  assert.match(calls.at(-1).instructions, /Review the milestones/);
  await chat("Disable skill Brief");
  assert.equal(c.library.skills(id)[0].enabled, false);
  c.library.modify(id, { action: "delete", key: c.library.skills(id)[0].id });
  assert.equal(c.library.skills(other).length, 0);
});
test("ambiguous deletions preserve all notes, exact edits respect size bounds and duplicates", async (t) => {
  const { chat, id, c } = workspace(t);
  await chat("Remember: Use metric units");
  await chat("Remember: Use UTC");
  await chat("Forget Use");
  assert.equal(c.library.notes(id).length, 2);
  await chat("Forget memory 2");
  assert.equal(c.library.notes(id)[0].body, "Use metric units");
  await assert.rejects(chat("Remember " + "x".repeat(1201)));
  await chat("Forget everything about me.");
  assert.deepEqual(c.library.notes(id), []);
});
