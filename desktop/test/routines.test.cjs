"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const { Routines, nextRun } = require("../routines.cjs");
const { Store } = require("../store.cjs");
const { Coordinator } = require("../coordinator.cjs");
test("weekday schedules advance across the weekend without running twice", () => {
  const friday = new Date(2026, 11, 25, 9).getTime();
  assert.equal(
    nextRun("0 9 * * 1-5", friday),
    new Date(2026, 11, 28, 9).getTime(),
  );
  assert.equal(nextRun("0 9 * * 5", friday), new Date(2027, 0, 1, 9).getTime());
  assert.throws(() => nextRun("0 29 * * *", friday));
});
test("local scheduled runs are claimed once, skip missed work, and follow bot removal", async (t) => {
  const s = new Store(":memory:");
  const c = new Coordinator(s, { infer: async () => "local test" });
  t.after(() => {
    c.close();
    s.close();
  });
  const id = s.get("selected");
  let now = new Date(2026, 11, 28, 8).getTime();
  const r = new Routines(s, c, () => now);
  const spec = {
    name: "Morning",
    prompt: "Plan",
    trigger: { type: "cron", schedule: "5 8 * * *" },
  };
  const [a] = r.call("createAgentAutomation", { id, spec });
  r.tick();
  assert.equal(c.active.size, 0);
  now += 300000;
  r.tick();
  r.tick();
  await c.active.get(id).done;
  assert.equal(r.all(id)[0].runs[0].status, "succeeded");
  assert.equal(s.page({ id }).entries.length, 2);
  now += 86400000 + 120000;
  r.tick();
  assert.equal(c.active.size, 0);
  r.call("setAgentAutomationEnabled", {
    id,
    automationId: a.id,
    isEnabled: false,
  });
  assert.equal(r.all(id)[0].nextRunAt, null);
  c.call("deleteAgents", { ids: [id] });
  assert.deepEqual(r.list(), []);
});
test("routines pause before a changed endpoint or membership can receive prior history", (t) => {
  const s = new Store(":memory:");
  const c = new Coordinator(s, { infer: async () => "unexpected" });
  t.after(() => {
    c.close();
    s.close();
  });
  const id = s.get("selected");
  const other = s.create({ name: "Other" });
  const group = s.create({ name: "Shared", memberIds: [id, other.id] }, true);
  const config = {
    base: "https://a.example/v1",
    model: "one",
    protocol: "chat",
  };
  const chosen = s.saveModel(config);
  s.choose(id, chosen);
  let now = new Date(2026, 11, 25, 9).getTime();
  const r = new Routines(s, c, () => now);
  const spec = {
    name: "Review",
    prompt: "Plan",
    trigger: { type: "cron", schedule: "1 9 * * *" },
  };
  const [routine] = r.call("createAgentAutomation", { id: group.id, spec });
  s.saveModel({ ...config, id: chosen, name: "Renamed" });
  r.tick();
  assert.equal(r.all(group.id)[0].isEnabled, true);
  s.saveModel({ ...config, id: chosen, base: "https://b.example/v1" });
  now += 60000;
  r.tick();
  assert.equal(c.active.size, 0);
  assert.equal(r.all(group.id)[0].isEnabled, false);
  assert.match(r.all(group.id)[0].pauseReason, /Review/);
  r.call("setAgentAutomationEnabled", {
    id: group.id,
    automationId: routine.id,
    isEnabled: true,
  });
  assert.equal(r.all(group.id)[0].isEnabled, true);
  s.update(group.id, { memberIds: [id] });
  r.tick();
  assert.equal(r.all(group.id)[0].isEnabled, false);
});

test("asking in chat opens a local draft without creating work or contacting a model", (t) => {
  const { routineDraft } = require("../routines.cjs");
  assert.equal(
    routineDraft("Every weekday at 9:15am, write a brief").schedule,
    "15 9 * * 1-5",
  );
  assert.equal(
    routineDraft("every Saturday at 12 PM review tasks").schedule,
    "0 12 * * 6",
  );
  assert.equal(routineDraft("Daily at 12am: test").schedule, "0 0 * * *");
  assert.equal(
    routineDraft("Every Monday 20:25 review").schedule,
    "25 20 * * 1",
  );
  assert.equal(routineDraft("Every day I enjoy walking"), null);
  assert.throws(() => routineDraft("Every weekday 31:55 check the news"));
  const s = new Store(":memory:");
  let draft;
  const c = new Coordinator(s, {
    notify: (type, data) => {
      if (type === "draftRoutine") draft = data;
    },
  });
  t.after(() => {
    c.close();
    s.close();
  });
  const id = s.get("selected");
  const prompt = {
    agentId: id,
    clientNonce: "draft",
    prompt: "Remind me every Tuesday at 4 pm to read the report",
  };
  c.call("sendPrompt", prompt);
  assert.deepEqual(draft, {
    id,
    name: "read the report",
    prompt: "Send this reminder now: read the report",
    schedule: "0 16 * * 2",
  });
  assert.deepEqual(c.routines.all(id), []);
  assert.equal(c.active.size, 0);
  assert.equal(
    s.page({ id }).entries.every((e) => e.localOnly),
    true,
  );
});
