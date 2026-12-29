"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const { createServer } = require("node:http");
const { validate, generate, listModels, events } = require("../models.cjs");
const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");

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

test("discovery tolerates local catalogs, omits invalid IDs and reports missing lists", async (t) => {
  const catalogs = [
    { models: [null, { name: " m " }, { model: "n" }, { id: "\n" }, "m", 5] },
    ["a", "b"],
    null,
    { data: { id: "invalid" } },
  ];
  const base = await fixture(t, (_, res) =>
    res.end(JSON.stringify(catalogs.shift())),
  );
  assert.deepEqual(await listModels({ base }), ["m", "n"]);
  assert.deepEqual(await listModels({ base }), ["a", "b"]);
  await assert.rejects(listModels({ base }), /exact model ID/);
  await assert.rejects(listModels({ base }), /exact model ID/);
});

test("completed Responses snapshots are consumed once, including refusal text", async (t) => {
  let count = 0;
  const base = await fixture(t, (_, res) => {
    res.writeHead(200, { "content-type": "text/event-stream" });
    const send = (event) =>
      res.write("data: " + JSON.stringify(event) + "\n\n");
    const part = { type: "refusal", refusal: "Declined" };
    if (++count === 1)
      send({ type: "response.refusal.delta", delta: "Declined" });
    send({
      type: "response.completed",
      response: { output: [{ content: [part] }] },
    });
    res.end();
  });
  const c = { base, protocol: "responses", model: "m" };
  for (let i = 0; i < 2; i++) {
    const updates = [];
    assert.equal(
      await generate(c, { ...args, onText: (txt) => updates.push(txt) }),
      "Declined",
    );
    assert.deepEqual(updates, ["Declined"]);
  }
});

test("incomplete replies keep the partial output and report truncation", async (t) => {
  const failures = [
    { choices: [{ message: { content: "Partial" }, finish_reason: "length" }] },
    { content: [{ text: "Partial" }], stop_reason: "max_tokens" },
    { type: "response.incomplete", response: { output_text: "Partial" } },
  ];
  const base = await fixture(t, (_, res) =>
    res.end(JSON.stringify(failures.shift(), null, 2)),
  );
  for (const protocol of ["chat", "messages", "responses"]) {
    const updates = [];
    await assert.rejects(
      generate(
        { base, protocol, stream: false, model: "m" },
        { ...args, onText: (txt) => updates.push(txt) },
      ),
      /before finishing/,
    );
    assert.deepEqual(updates, ["Partial"]);
  }
});

test("native Ollama lists local tags and streams chat text without internal reasoning", async (t) => {
  const server = await fixture(t, (req, res, body) => {
    if (req.url === "/v1/api/tags") {
      assert.equal(req.method, "GET");
      return res.end(
        JSON.stringify({ models: [{ name: "tiny:latest", size: 10 }] }),
      );
    }
    assert.equal(req.url, "/v1/api/chat");
    assert.deepEqual(body.messages, [
      { role: "system", content: args.instructions },
      ...args.messages,
    ]);
    assert.equal(body.stream, true);
    res.writeHead(200, { "content-type": "application/x-ndjson" });
    for (const message of [
      { thinking: "Never display" },
      { content: "A" },
      { content: "🌎" },
    ])
      res.write(JSON.stringify({ message, done: false }) + "\n");
    res.end(JSON.stringify({ message: { content: "!" }, done: true }));
  });
  for (const suffix of ["", "/", "/api/", "/api/chat", "/api/tags"]) {
    const c = validate({
      base: server + suffix,
      protocol: "ollama",
      model: "tiny:latest",
    });
    assert.equal(c.base, server);
  }
  const c = validate({
    base: server + "/api",
    protocol: "ollama",
    model: "tiny:latest",
  });
  assert.deepEqual(await listModels(c), ["tiny:latest"]);
  const updated = [];
  assert.equal(
    await generate(c, { ...args, onText: (t) => updated.push(t) }),
    "A🌎!",
  );
  assert.deepEqual(updated, ["A", "A🌎", "A🌎!"]);
});

for (const protocol of ["chat", "messages", "responses", "ollama"]) {
  test(
    protocol +
      " sends only opted-in images in the correct format and decodes a full reply",
    async (t) => {
      const dir = fs.mkdtempSync(path.join(os.tmpdir(), "openbot-vision-"));
      t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
      const image = path.join(dir, "pixel.png");
      const data =
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=";
      fs.writeFileSync(image, Buffer.from(data, "base64"));
      const url = "data:image/png;base64," + data;
      const formats = {
        chat: { type: "image_url", image_url: { url } },
        responses: { type: "input_image", image_url: url },
        messages: {
          type: "image",
          source: { type: "base64", media_type: "image/png", data },
        },
      };
      const replies = {
        chat: { choices: [{ message: { content: "Ready" } }] },
        responses: {
          output: [
            {
              type: "message",
              content: [{ type: "output_text", text: "Ready" }],
            },
          ],
        },
        messages: { content: [{ type: "text", text: "Ready" }] },
        ollama: {
          message: { role: "assistant", content: "Ready" },
          done: true,
        },
      };
      let calls = 0;
      const base = await fixture(t, (_, res, body) => {
        calls++;
        assert.equal(body.stream, false);
        const sent = (body.messages ?? body.input).at(-1);
        assert.equal(sent.role, "user");
        if (protocol === "ollama") {
          assert.deepEqual(sent.images, [data]);
          assert.equal(sent.content, "Describe");
        } else {
          assert.deepEqual(sent.content, [
            {
              type: protocol === "responses" ? "input_text" : "text",
              text: "Describe",
            },
            formats[protocol],
          ]);
        }
        assert.doesNotMatch(JSON.stringify(body), /pixel\.png|openbot-vision/);
        if (protocol === "responses") assert.equal(body.store, false);
        res.end(JSON.stringify(replies[protocol], null, 2));
      });
      const config = validate({
        base,
        protocol,
        model: "vision",
        stream: false,
      });
      const request = {
        ...args,
        messages: [
          {
            role: "user",
            content: "Describe",
            images: [{ path: image, mime: "image/png" }],
          },
        ],
      };
      await assert.rejects(generate(config, request), /Enable images/);
      assert.equal(calls, 0);
      assert.equal(
        await generate({ ...config, images: true }, request),
        "Ready",
      );
      assert.equal(calls, 1);
    },
  );
}
test("an image connection sends only the prompt and selected image model to its own generation route", async (t) => {
  const { generateImage } = require("../models.cjs");
  const calls = [];
  const bytes = fs.readFileSync(
    path.resolve(__dirname, "../../assets/provider-icons/xai.png"),
  );
  const base = await fixture(t, (req, res, data) => {
    calls.push({ route: req.url, data });
    res.writeHead(200, { "content-type": "application/json" });
    res.end(
      JSON.stringify({
        data: [
          calls.length === 1
            ? { b64_json: bytes.toString("base64") }
            : { url: "https://elsewhere.invalid/image.png" },
        ],
      }),
    );
  });
  const c = validate({
    base,
    model: "chatbot",
    protocol: "chat",
    imageModel: "illustrator",
  });
  const signal = AbortSignal.timeout(12000);
  await assert.rejects(
    generateImage({ ...c, imageModel: null }, "Sunny", signal),
  );
  assert.deepEqual(await generateImage(c, "Sunny", signal), bytes);
  assert.deepEqual(calls, [
    {
      route: "/v1/images/generations",
      data: { model: "illustrator", prompt: "Sunny", n: 1 },
    },
  ]);
  await assert.rejects(generateImage(c, "A second test", signal), /base64/);
  assert.equal(calls.length, 2);
});
