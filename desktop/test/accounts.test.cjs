"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs"),
  path = require("node:path"),
  os = require("node:os");
const { validate } = require("../models.cjs");
const { Accounts } = require("../accounts.cjs");
const { EventEmitter, once } = require("node:events");
const { createServer } = require("node:http");
const models = require("../models.cjs");
test("login is staged until Save, restores on restart, and disconnects locally", async (t) => {
  const a = fixture(t, process.execPath);
  const server = createServer((req, res) => {
    res.setHeader("Content-Type", "application/json");
    if (req.headers.authorization !== "Bearer test-local-key") {
      res.writeHead(401);
      return res.end();
    }
    if (req.url === "/v1/models")
      return res.end(JSON.stringify({ data: [{ id: "demo" }] }));
    assert.equal(req.url, "/v1/chat/completions");
    res.end(JSON.stringify({ choices: [{ message: { content: "Ready" } }] }));
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  t.after(() => {
    server.close();
    models.setAccounts(null);
  });
  const start = async () => ({
    base: "http://127.0.0.1:" + server.address().port + "/v1",
    key: "test-local-key",
  });
  const child = new EventEmitter();
  child.stdout = new EventEmitter();
  child.stderr = new EventEmitter();
  a.launch = async () => ({ child });
  a.start = start;
  await a.login("codex");
  child.stdout.emit("data", "User code: DEMO-1234\n");
  assert.equal(a.status("codex").code, "DEMO-1234");
  const done = once(child, "ready");
  const complete = a.complete.bind(a);
  a.complete = async (s) => {
    await complete(s);
    child.emit("ready");
  };
  child.emit("close", 0);
  await done;
  assert.deepEqual(a.status("codex"), { ids: ["demo"] });
  await assert.rejects(a.connect(model.base));
  assert.throws(() => a.commit(model.base, "missing"));
  a.commit(model.base, "demo");
  const b = new Accounts(path.dirname(a.root), process.execPath);
  b.start = start;
  models.setAccounts(b);
  let answer = "";
  await models.generate(
    { ...model, stream: false },
    {
      signal: AbortSignal.timeout(3000),
      messages: [{ role: "user", content: "hello" }],
      instructions: "hello",
      onText: (chunk) => (answer += chunk),
    },
  );
  assert.equal(answer, "Ready");
  await assert.rejects(b.login("../codex"));
  b.forget(model.base);
  await assert.rejects(b.connect(model.base));
});
const model = {
  provider: "account",
  protocol: "chat",
  base: "https://codex.openbot.invalid/v1",
  model: "demo",
};
test("account routing cannot be redirected or supplied with an API key", () => {
  assert.equal(validate(model).provider, "account");
  for (const patch of [
    { base: "https://evil.test/v1" },
    { base: "https://other.openbot.invalid/v1" },
    { protocol: "messages" },
    { key: "secret" },
  ])
    assert.throws(() => validate({ ...model, ...patch }));
});
function fixture(t, exe) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "openbot-accounts-"));
  const manager = new Accounts(dir, exe);
  t.after(() => {
    manager.close();
    fs.rmSync(dir, { recursive: true, force: true, maxRetries: 10 });
  });
  return manager;
}
test("missing helper or session fails closed without a network fallback", async (t) => {
  const a = fixture(t, "missing");
  assert.deepEqual(a.labels, {});
  await assert.rejects(a.connect(model.base), /sign in/i);
  await assert.rejects(a.login("../outside"));
});
test(
  "bundled helper only accepts authenticated loopback requests",
  { skip: !process.env.OPENBOT_TEST_PROXY },
  async (t) => {
    const a = fixture(t, path.resolve(process.env.OPENBOT_TEST_PROXY));
    const session = a.create("codex");
    const c = await a.start(session);
    assert.match(c.base, /^http:\/\/127\.0\.0\.1:\d+\/v1$/);
    assert.equal((await fetch(c.base + "/models")).status, 401);
    assert.equal(
      (
        await fetch(c.base + "/models", {
          headers: { Authorization: "Bearer " + c.key },
        })
      ).status,
      200,
    );
    a.stop(session);
  },
);
