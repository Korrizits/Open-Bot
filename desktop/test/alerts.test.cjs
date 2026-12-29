"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const { EventEmitter } = require("node:events");
const { replyAlerts } = require("../alerts.cjs");
const { Store } = require("../store.cjs");
const { Coordinator } = require("../coordinator.cjs");

test("opt-in alerts fire once per completed group turn and never on stop", async (t) => {
  const store = new Store(":memory:");
  const finished = [];
  const c = new Coordinator(store, {
    infer: async () => "Private reply",
    notify: (event, data) => {
      if (event === "finished") finished.push(data);
    },
  });
  t.after(() => {
    c.close();
    store.close();
  });
  const first = store.get("selected");
  const second = store.create({ name: "Private name" });
  const group = store.create({ memberIds: [first, second.id] }, true);
  async function run(clientNonce, stop = false) {
    c.send({ agentId: group.id, clientNonce, prompt: "Private request" });
    const { done } = c.active.get(group.id);
    if (stop) c.stop(group.id);
    await done;
  }
  await run("default");
  assert.deepEqual(finished, []);
  c.call("setAgentNotifyOnUpdates", { id: group.id, isEnabled: true });
  await run("finish");
  await run("cancel", true);
  c.call("setAgentNotifyOnUpdates", { id: group.id, isEnabled: false });
  await run("disabled");
  assert.deepEqual(finished, [{ id: group.id, failed: false }]);
});

test("alerts omit chat details, suppress focused conversations and ignore stale clicks", () => {
  const shown = [];
  const opened = [];
  class Notification extends EventEmitter {
    static isSupported() {
      return true;
    }
    constructor(data) {
      super();
      this.data = data;
    }
    show() {
      shown.push(this);
    }
    close() {
      this.emit("close");
    }
  }
  let unavailable = 0;
  const alerts = replyAlerts({
    Notification,
    viewing: (id) => id === "focused",
    open: (id) => opened.push(id),
    unavailable: () => unavailable++,
  });
  alerts.show("focused");
  assert.equal(shown.length, 0);
  alerts.show("secret");
  alerts.show("secret", true);
  assert.equal(shown.length, 2);
  assert.ok(
    shown.every(
      (n) => n.data.silent && !JSON.stringify(n.data).includes("secret"),
    ),
  );
  shown[0].emit("click");
  assert.deepEqual(opened, []);
  shown[1].emit("click");
  assert.deepEqual(opened, ["secret"]);
  alerts.show("removed");
  alerts.prune(() => []);
  shown.at(-1).emit("click");
  assert.equal(opened.length, 1);
  alerts.show("blocked");
  shown.at(-1).emit("failed");
  assert.equal(unavailable, 1);
  alerts.close();
});
