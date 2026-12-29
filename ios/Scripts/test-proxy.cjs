"use strict";
const assert = require("node:assert/strict");
const { spawn } = require("node:child_process");
const path = require("node:path");
const http = require("node:http");

const root = path.resolve(__dirname, "../..");
const routes = {
  "/v1/chat/completions": [
    "choices",
    { choices: [{ delta: { content: "Local 🌅" } }] },
  ],
  "/v1/messages": [
    "messages",
    { type: "content_block_delta", delta: { text: "Local 🌅" } },
  ],
  "/v1/responses": [
    "responses",
    { type: "response.output_text.delta", delta: "Local 🌅" },
  ],
  "/v1/api/chat": ["ollama", { message: { content: "Local 🌅" }, done: true }],
  "/v1/models/fixture:streamGenerateContent?alt=sse": [
    "gemini",
    {
      candidates: [
        {
          content: {
            parts: [{ thought: true, text: "hidden" }, { text: "Local 🌅" }],
          },
        },
      ],
    },
  ],
};
const seen = new Set();
const probes = new Set();
let redirects = 0;
let catalogs = 0;
const fixture = http.createServer(async (req, res) => {
  try {
    assert.ok(req.url !== "/wrong-host", "unexpected redirect");
    if (req.url.startsWith("/redirect/")) {
      redirects++;
      res.writeHead(307, { Location: "/wrong-host" }).end();
      return;
    }
    if (req.method === "GET") {
      assert.ok(req.url === "/v1/models" || req.url === "/v1/api/tags");
      assert.equal(req.headers.accept, "application/json");
      assert.ok(!req.headers["content-length"]);
      if (req.headers["x-goog-api-key"]) {
        assert.equal(req.headers["x-goog-api-key"], "fixture-only");
        assert.equal(req.headers.authorization, undefined);
      } else if (req.headers["anthropic-version"]) {
        assert.equal(req.headers["x-api-key"], "fixture-only");
        assert.equal(req.headers.authorization, undefined);
      } else {
        assert.equal(req.headers.authorization, "Bearer fixture-only");
      }
      catalogs++;
      const body = req.headers["x-goog-api-key"]
        ? { models: [{ name: "models/test" }, { name: "models/fixture" }] }
        : req.url === "/v1/api/tags"
          ? { models: [{ name: "test" }, { model: "fixture" }] }
          : { data: [{ id: "test" }, { id: "fixture" }, { id: "test" }] };
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(JSON.stringify(body));
      return;
    }
    assert.equal(req.method, "POST");
    const check = req.url.startsWith("/check/");
    const [style, value] = routes[check ? req.url.slice(6) : req.url];
    (check ? probes : seen).add(style);
    if (check) {
      assert.equal(req.headers.authorization, undefined);
      assert.equal(req.headers["x-goog-api-key"], undefined);
      assert.equal(req.headers["x-api-key"], undefined);
    } else if (style === "gemini") {
      assert.equal(req.headers["x-goog-api-key"], "fixture-only");
      assert.equal(req.headers.authorization, undefined);
    } else if (style === "messages") {
      assert.equal(req.headers["x-api-key"], "fixture-only");
    } else {
      assert.equal(req.headers.authorization, "Bearer fixture-only");
    }
    let raw = "";
    for await (const chunk of req) raw += chunk;
    const body = JSON.parse(raw);
    const instruction = check
      ? "This is a connection test."
      : "Synthetic prompt";
    const question = check ? "Reply with OK." : "Hello!";
    assert.ok(!raw.includes("private marker"));
    if (style === "gemini") {
      assert.equal(body.systemInstruction.parts[0].text, instruction);
      assert.equal(body.contents.length, 1);
      assert.equal(body.contents.at(-1).parts[0].text, question);
    } else {
      assert.equal(body.model, "fixture");
      assert.equal(body.stream, true);
      const messages = body.messages ?? body.input;
      const system = body.system ?? body.instructions;
      assert.equal(messages.length, system ? 1 : 2);
      assert.equal(system ?? messages[0].content, instruction);
      assert.equal(messages.at(-1).content, question);
    }
    const stream = style !== "ollama";
    res.writeHead(200, {
      "Content-Type": stream ? "text/event-stream" : "application/x-ndjson",
    });
    const row = JSON.stringify(value);
    const bytes = Buffer.from(
      stream ? "data: " + row + "\r\n\r\ndata: [DONE]\r\n\r\n" : row + "\n",
    );
    for (const byte of bytes) res.write(Buffer.from([byte]));
    res.end();
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
    res.writeHead(400).end();
  }
});
fixture.listen(0, "127.0.0.1", () => {
  const test = spawn(
    "swift",
    [
      "test",
      "--jobs",
      "2",
      "--package-path",
      "ios",
      "--scratch-path",
      "build/ios-work/SwiftPM",
      ...(process.argv.includes("--all") ? [] : ["--filter", "directLoopback"]),
    ],
    {
      cwd: root,
      stdio: "inherit",
      env: {
        ...process.env,
        OPENBOT_IOS_LOOPBACK: String(fixture.address().port),
      },
    },
  );
  test.on("error", () => {
    process.exitCode = 1;
    fixture.close();
  });
  test.on("exit", (code) => {
    fixture.close();
    if (
      code ||
      seen.size !== 5 ||
      probes.size !== 5 ||
      redirects !== 10 ||
      catalogs !== 5
    )
      process.exitCode = 1;
    else if (!process.exitCode)
      console.log(
        "Discovery, isolated connection checks and streaming passed for all five protocols with redirects blocked.",
      );
  });
});
