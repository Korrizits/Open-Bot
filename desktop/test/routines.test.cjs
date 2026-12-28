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
