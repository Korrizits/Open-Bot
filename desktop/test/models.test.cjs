"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const { createServer } = require("node:http");
const { validate, generate, listModels, events } = require("../models.cjs");
async function fixture(t, handle) {
  const server = createServer(async (req, res) => {
    let s = "";
    for await (const c of req) s += c;
    handle(req, res, s && JSON.parse(s));
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  t.after(() => {
    server.closeAllConnections();
    server.close();
  });
  return "http://127.0.0.1:" + server.address().port + "/v1";
}
const args = {
  instructions: "Be helpful",
  messages: [{ role: "user", content: "Hello" }],
  signal: new AbortController().signal,
  onText() {},
};
test("custom hosts are HTTPS or loopback, strip route suffixes, preserve deployment prefixes", () => {
  for (const base of [
    "http://example.com",
    "http://localhost.example.com",
    "file:///tmp",
    "https://x.invalid?a=b",
    "https://x.invalid/#hi",
    "https://hello@x.invalid",
    "http://127.0.0.1@x.invalid",
  ])
    assert.throws(() => validate({ base, model: "m", protocol: "chat" }));
  assert.equal(
    validate({
      protocol: "chat",
      base: "https://api.test/prefix/v1/chat/completions/",
      model: "custom/a",
    }).base,
    "https://api.test/prefix/v1",
  );
});
test("SSE parser tolerates split UTF-8 and keepalive frames", async () => {
  const b = Buffer.from(':hi\r\ndata: {"x":"🌎"}\r\n\r\ndata: [DONE]\n\n');
  const stream = new ReadableStream({
    start(c) {
      for (const v of b) c.enqueue(Uint8Array.of(v));
      c.close();
    },
  });
  assert.deepEqual(await Array.fromAsync(events(new Response(stream))), [
    { x: "🌎" },
  ]);
});
for (const [protocol, path, packets] of [
  [
    "chat",
    "chat/completions",
    ["Hello", " 🌐"].map((content) => ({ choices: [{ delta: { content } }] })),
  ],
  [
    "responses",
    "responses",
    ["Hello", " 🌐"].map((delta) => ({
      type: "response.output_text.delta",
      delta,
    })),
  ],
  [
    "messages",
    "messages",
    ["Hello", " 🌐"].map((text) => ({
      type: "content_block_delta",
      delta: { text },
    })),
  ],
])
  test(
    protocol + " streams incremental updates and authenticates model discovery",
    async (t) => {
      const base = await fixture(t, (req, res, body) => {
        if (protocol === "messages") {
          assert.equal(req.headers["x-api-key"], "test");
          assert.equal(req.headers.authorization, undefined);
        } else assert.equal(req.headers.authorization, "Bearer test");
        if (req.url === "/v1/models")
          return res.end(JSON.stringify({ data: [{ id: "m" }, { id: "m" }] }));
        assert.equal(req.url, "/v1/" + path);
        assert.equal(body.model, "m");
        assert.equal((body.messages || body.input).at(-1).content, "Hello");
        assert.equal(
          body.system ?? body.instructions ?? body.messages[0].content,
          args.instructions,
        );
        res.writeHead(200, { "content-type": "text/event-stream" });
        for (const packet of packets)
          res.write("data: " + JSON.stringify(packet) + "\n\n");
        res.end("data: [DONE]\n\n");
      });
      const c = { ...validate({ base, protocol, model: "m" }), key: "test" };
      assert.deepEqual(await listModels(c), ["m"]);
      const updates = [];
      assert.equal(
        await generate(c, { ...args, onText: (t) => updates.push(t) }),
        "Hello 🌐",
      );
      assert.deepEqual(updates, ["Hello", "Hello 🌐"]);
    },
  );
test("plain JSON replies work on local servers without streaming", async (t) => {
  const base = await fixture(t, (_, res, body) => {
    assert.equal(body.stream, false);
    res.writeHead(200, { "Content-Type": "application/json" });
    res.end(JSON.stringify({ choices: [{ message: { content: "Hi" } }] }));
  });
  assert.equal(
    await generate({ base, protocol: "chat", model: "m", stream: false }, args),
    "Hi",
  );
});
test("redirects are never followed and error bodies cannot echo keys into chat", async (t) => {
  let calls = 0;
  const base = await fixture(t, (_, res) => {
    calls++;
    res.writeHead(calls === 1 ? 302 : 401, { location: "/invalid" });
    res.end("sensitive request");
  });
  const c = { base, protocol: "chat", model: "m" };
  await assert.rejects(generate(c, args), /Cannot reach/);
  await assert.rejects(generate(c, args), /401(?!.*sensitive)/);
  assert.equal(calls, 2);
});
test("a user can abort a stalled provider", async (t) => {
  const controller = new AbortController();
  const base = await fixture(t, () => controller.abort());
  await assert.rejects(
    generate(
      { base, protocol: "chat", model: "m" },
      { ...args, signal: controller.signal },
    ),
    { name: "AbortError" },
  );
});
