"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const { imagePrompt, createPicture } = require("../pictures.cjs");
const { Files } = require("../files.cjs");
const { Store } = require("../store.cjs");
const { Coordinator } = require("../coordinator.cjs");
const fs = require("node:fs"),
  os = require("node:os"),
  path = require("node:path");
const { createServer } = require("node:http");
const png = Buffer.from(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4//8/AwAI/AL+KDvzeAAAAABJRU5ErkJggg==",
  "base64",
);
const fixture = async (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "openbot-picture-"));
  const sent = [];
  const store = new Store(":memory:");
  const files = new Files(dir);
  const server = createServer(async (req, res) => {
    let body = "";
    for await (const chunk of req) body += chunk;
    sent.push({ url: req.url, body: JSON.parse(body) });
    res.writeHead(200, { "content-type": "application/json" });
    res.end(JSON.stringify({ data: [{ b64_json: png.toString("base64") }] }));
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const id = store.get("selected");
  const model = store.saveModel({
    name: "Test",
    model: "chat",
    imageModel: "drawing",
    base: "http://127.0.0.1:" + server.address().port + "/v1",
    protocol: "chat",
  });
  store.choose(id, model);
  t.after(() => {
    store.close();
    server.closeAllConnections();
    server.close();
    fs.rmSync(dir, { recursive: true, force: true });
  });
  return { files, store, id, sent, model };
};
test("image commands require an explicit generation request", () => {
  assert.equal(imagePrompt("/image wide mountain view"), "wide mountain view");
  assert.equal(
    imagePrompt("Please create an image of a warm beach."),
    "a warm beach.",
  );
  assert.equal(imagePrompt("Describe an image of a warm beach."), null);
  assert.equal(imagePrompt("Create an image prompt."), null);
  assert.throws(() => imagePrompt("/image"));
});
test("only approved image descriptions reach the endpoint and the result is a local file", async (t) => {
  const { store, id, files, sent } = await fixture(t);
  let allowed = false;
  const c = new Coordinator(store, {
    attachments: files,
    confirmImage: async ({ model, description }) => {
      assert.equal(model, "drawing");
      assert.equal(description, "a green hill");
      return allowed;
    },
  });
  t.after(() => c.close());
  c.library.saveNote(id, "A private memory");
  for (const nonce of ["first", "second"]) {
    c.call("sendPrompt", {
      agentId: id,
      clientNonce: nonce,
      prompt: "/image a green hill",
    });
    await c.active.get(id).done;
    if (nonce === "first") {
      assert.equal(sent.length, 0);
      allowed = true;
    }
  }
  assert.deepEqual(sent, [
    {
      url: "/v1/images/generations",
      body: { model: "drawing", prompt: "a green hill", n: 1 },
    },
  ]);
  const entries = store.page({ id }).entries;
  assert.ok(entries.every((e) => e.localOnly));
  const [card] = c.displayEntries(entries.at(-1));
  assert.equal(card.kind, "user-attachment");
  assert.deepEqual(files.read(card.file_path), png);
  c.call("deleteAgents", { ids: [id] });
  assert.throws(() => files.read(card.file_path));
});
test("image approval is tied to the current connection and can be stopped without transmitting", async (t) => {
  const { store, id, files, sent, model } = await fixture(t);
  const connection = store.connection(id);
  const confirm = Promise.withResolvers();
  const c = new Coordinator(store, {
    attachments: files,
    confirmImage: () => confirm.promise,
  });
  t.after(() => c.close());
  c.call("sendPrompt", {
    agentId: id,
    clientNonce: "pending",
    prompt: "/image a bike",
  });
  const job = c.active.get(id);
  await new Promise(setImmediate);
  store.saveModel({ ...connection, id: model, imageModel: "other" });
  c.reconcileConnection(model);
  confirm.resolve(true);
  await job.done;
  assert.equal(sent.length, 0);
  const data = {
    store,
    id,
    files,
    connection,
    signal: new AbortController().signal,
    prompt: "a bike",
    confirm: async () => true,
  };
  await assert.rejects(createPicture(data), /changed/);
  await assert.rejects(
    createPicture({
      ...data,
      connection: store.connection(id),
      generate: async () => Buffer.from("text"),
    }),
    /PNG/,
  );
  assert.deepEqual(fs.readdirSync(files.dir), []);
});
