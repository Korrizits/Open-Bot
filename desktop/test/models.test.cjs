"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const { createServer } = require("node:http");
const {
  validate,
  generate,
  listModels,
  events,
  presets,
} = require("../models.cjs");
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
test("fixed hosted presets preserve each native API format and bind the selected destination", () => {
  const groups = {
    chat: "xai openrouter vercel kimi kimiChina deepseek deepInfra nebius siliconFlow mistral groq perplexity together fireworks cerebras cohere huggingFace nvidia sambaNova miniMax miniMaxChina zhipu zAI qwen qwenChina qwenUS",
    responses: "grok openai meta kimiCode kimiCodeChina perplexityAgent",
    messages: "anthropic",
    gemini: "gemini vertex",
    ollama: "ollamaCloud",
  };
  for (const [protocol, keys] of Object.entries(groups))
    for (const provider of keys.split(" ")) {
      assert.ok(presets[provider], provider);
      const [, base, format] = presets[provider];
      assert.equal(format, protocol, provider);
      assert.match(base, /^https:\/\//);
      const input = { provider, base, protocol, model: "test" };
      assert.equal(validate(input).base, base);
      assert.throws(
        () => validate({ ...input, base: "https://wrong.invalid" }),
        /provider/i,
      );
    }
});
test("regional presets bind resource identifiers to approved hosts and paths", () => {
  for (const [provider, location, base] of [
    [
      "aws",
      "us-east-1",
      "https://bedrock-runtime.us-east-1.amazonaws.com/openai/v1",
    ],
    ["azure", "demo", "https://demo.openai.azure.com/openai/v1"],
    [
      "cloudflare",
      "a".repeat(32),
      "https://api.cloudflare.com/client/v4/accounts/" +
        "a".repeat(32) +
        "/ai/v1",
    ],
    [
      "qwenWorkspace",
      "demo.cn-beijing",
      "https://demo.cn-beijing.maas.aliyuncs.com/compatible-mode/v1",
    ],
  ]) {
    const input = { provider, location, base, protocol: "chat", model: "test" };
    assert.equal(validate(input).location, location);
    for (const bad of [
      "",
      "other.invalid/",
      "a@b",
      "demo.fake-region",
      "test?",
      "a\nb",
    ])
      assert.throws(() =>
        validate({
          ...input,
          location: bad,
          base: base.replace(location, bad),
        }),
      );
    assert.throws(() =>
      validate({ ...input, base: "https://wrong.invalid" }, true),
    );
  }
});
test("Gemini discovery and streaming use header authentication, safe IDs and visible text only", async (t) => {
  const base = await fixture(t, (req, res, body) => {
    assert.equal(req.headers["x-goog-api-key"], "secret");
    assert.equal(req.headers.authorization, undefined);
    if (req.url === "/v1/models")
      return res.end(
        JSON.stringify({
          models: [
            {
              name: "models/gemini-test",
              supportedGenerationMethods: ["generateContent"],
            },
            {
              name: "models/embed",
              supportedGenerationMethods: ["embedContent"],
            },
            { name: "models/../outside" },
            { name: "models/bad?key=x" },
          ],
        }),
      );
    assert.equal(
      req.url,
      "/v1/models/gemini-test:streamGenerateContent?alt=sse",
    );
    assert.deepEqual(body, {
      systemInstruction: { parts: [{ text: "Be helpful" }] },
      contents: [
        { role: "model", parts: [{ text: "Hi" }] },
        { role: "user", parts: [{ text: "Hello" }] },
      ],
    });
    res.writeHead(200, { "content-type": "text/event-stream" });
    for (const text of ["hello", " there"])
      res.write(
        "data: " +
          JSON.stringify({
            candidates: [
              {
                content: {
                  parts: [{ text: "hidden", thought: true }, { text }],
                },
              },
            ],
          }) +
          "\n\n",
      );
    res.end();
  });
  const config = {
    ...validate({
      base: base + "/models",
      protocol: "gemini",
      model: "models/gemini-test",
    }),
    key: "secret",
  };
  assert.deepEqual(await listModels(config), ["gemini-test"]);
  assert.equal(
    await generate(config, {
      ...args,
      messages: [{ role: "assistant", content: "Hi" }, ...args.messages],
    }),
    "hello there",
  );
  for (const model of [
    "../test",
    "models/../go",
    "a/b",
    "a?key=b",
    "%2f",
    "a:bad",
  ])
    assert.throws(() => validate({ ...config, model }), /model ID/);
});
test("Gemini keeps truncated text but never emits blocked output", async (t) => {
  let n = 0;
  const base = await fixture(t, (_, res) =>
    res.end(
      JSON.stringify(
        n++
          ? {
              promptFeedback: { blockReason: "SAFETY" },
              candidates: [
                {
                  finishReason: "MAX_TOKENS",
                  content: { parts: [{ text: "hidden" }] },
                },
              ],
            }
          : {
              candidates: [
                {
                  finishReason: "MAX_TOKENS",
                  content: { parts: [{ text: "partial" }] },
                },
              ],
            },
      ),
    ),
  );
  const config = validate({
    base,
    protocol: "gemini",
    model: "gemini-test",
    stream: false,
  });
  const seen = [];
  const options = { ...args, onText: (text) => seen.push(text) };
  await assert.rejects(generate(config, options), /shorter reply/);
  assert.deepEqual(seen, ["partial"]);
  await assert.rejects(generate(config, options), /declined/);
  assert.deepEqual(seen, ["partial"]);
});
test("Gemini streams the final visible part before reporting a token limit", async (t) => {
  const base = await fixture(t, (_, res) => {
    res.writeHead(200, { "content-type": "text/event-stream" });
    for (const candidate of [
      { content: { parts: [{ text: "First " }] } },
      {
        finishReason: "MAX_TOKENS",
        content: {
          parts: [{ thought: true, text: "hidden" }, { text: "last" }],
        },
      },
    ])
      res.write(
        "data: " + JSON.stringify({ candidates: [candidate] }) + "\n\n",
      );
    res.end();
  });
  const config = validate({
    base,
    protocol: "gemini",
    model: "gemini-test",
    stream: true,
  });
  const seen = [];
  await assert.rejects(
    generate(config, { ...args, onText: (text) => seen.push(text) }),
    /shorter reply/,
  );
  assert.deepEqual(seen, ["First ", "First last"]);
});
test("public catalogs omit the saved credential and exclude non-chat models", async (t) => {
  const calls = [];
  t.mock.method(globalThis, "fetch", async (url, { headers }) => {
    calls.push({ url, headers });
    return Response.json({
      data: [
        { id: "text", type: "language" },
        { id: "image", type: "image" },
        { id: "no-text", type: "language", modalities: { output: ["audio"] } },
        { id: "bidi\u202e", type: "language" },
      ],
    });
  });
  const c = validate(
    {
      provider: "vercel",
      base: "https://ai-gateway.vercel.sh/v1",
      protocol: "chat",
    },
    true,
  );
  assert.deepEqual(await listModels({ ...c, key: "sensitive" }), ["text"]);
  assert.deepEqual(calls, [
    {
      url: "https://ai-gateway.vercel.sh/v1/models",
      headers: { "Content-Type": "application/json" },
    },
  ]);
});
test("Azure uses only its resource and api-key header and rejects unsupported discovery", async (t) => {
  const calls = [];
  t.mock.method(globalThis, "fetch", async (url, { headers }) => {
    calls.push({ url, headers });
    return Response.json({ choices: [{ message: { content: "Hi" } }] });
  });
  const c = {
    ...validate({
      provider: "azure",
      location: "example",
      base: "https://example.openai.azure.com/openai/v1",
      protocol: "chat",
      model: "test",
    }),
    key: "fixture",
  };
  await assert.rejects(listModels(c), /model ID/);
  await assert.rejects(
    generate({ ...c, base: "https://wrong.invalid" }, args),
    /provider/,
  );
  assert.equal(await generate(c, args), "Hi");
  assert.deepEqual(calls, [
    {
      url: "https://example.openai.azure.com/openai/v1/chat/completions",
      headers: { "Content-Type": "application/json", "api-key": "fixture" },
    },
  ]);
});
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

for (const protocol of ["chat", "messages", "responses", "ollama", "gemini"]) {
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
        gemini: {
          candidates: [
            { content: { parts: [{ text: "Ready" }] }, finishReason: "STOP" },
          ],
        },
        ollama: {
          message: { role: "assistant", content: "Ready" },
          done: true,
        },
      };
      let calls = 0;
      const base = await fixture(t, (req, res, body) => {
        calls++;
        if (protocol === "gemini")
          assert.equal(req.url, "/v1/models/vision:generateContent");
        else assert.equal(body.stream, false);
        const sent = (body.messages ?? body.input ?? body.contents).at(-1);
        assert.equal(sent.role, "user");
        if (protocol === "gemini") {
          assert.deepEqual(sent.parts, [
            { text: "Describe" },
            { inlineData: { mimeType: "image/png", data } },
          ]);
        } else if (protocol === "ollama") {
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
