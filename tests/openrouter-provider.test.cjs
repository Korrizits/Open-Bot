"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const test = require("node:test");
const windowsTest = process.platform === "win32" ? test : test.skip;

const root = path.resolve(__dirname, "..");
const connectionPath = path.join(root, "src", "codex-connection.cjs");
const rendererPath = path.join(root, "src", "renderer", "codex-ui.js");
const stateKey = Symbol.for("codexbot.connection.state");

function environment(t) {
  const stateRoot = fs.mkdtempSync(path.join(os.tmpdir(), "open-bot-router-"));
  const previous = {
    stateRoot: process.env.CODEX_BOT_STATE_ROOT,
    authDir: process.env.GROK_BOT_CODEX_AUTH_DIR,
    fetch: global.fetch,
  };
  process.env.CODEX_BOT_STATE_ROOT = stateRoot;
  process.env.GROK_BOT_CODEX_AUTH_DIR = path.join(stateRoot, "oauth");
  globalThis[stateKey] = null;
  delete require.cache[require.resolve(connectionPath)];
  t.after(() => {
    if (previous.stateRoot == null) delete process.env.CODEX_BOT_STATE_ROOT;
    else process.env.CODEX_BOT_STATE_ROOT = previous.stateRoot;
    if (previous.authDir == null) delete process.env.GROK_BOT_CODEX_AUTH_DIR;
    else process.env.GROK_BOT_CODEX_AUTH_DIR = previous.authDir;
    global.fetch = previous.fetch;
    globalThis[stateKey] = null;
    delete require.cache[require.resolve(connectionPath)];
    fs.rmSync(stateRoot, { recursive: true, force: true });
  });
  return { stateRoot, connection: require(connectionPath) };
}

test("OpenRouter key validation distinguishes provider credentials", (t) => {
  const { connection } = environment(t);
  assert.throws(
    () => connection.validateOpenRouterApiKey(`sk-${"x".repeat(40)}`),
    /direct OpenAI key/i,
  );
  assert.throws(
    () => connection.validateOpenRouterApiKey(`pk_${"x".repeat(40)}`),
    /does not look like an OpenRouter key/i,
  );
  assert.throws(
    () => connection.validateOpenRouterApiKey("sk-or-v1-short"),
    /complete OpenRouter API key/i,
  );
  assert.doesNotThrow(() =>
    connection.validateOpenRouterApiKey(`sk-or-v1-${"x".repeat(40)}`),
  );
});

windowsTest("OpenRouter connect selects Ox Alpha and survives provider switches", async (t) => {
  const { stateRoot, connection } = environment(t);
  const requests = [];
  global.fetch = async (url, options) => {
    requests.push({ url: String(url), options });
    return new Response(JSON.stringify({ data: {} }), {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  };

  assert.throws(
    () => connection.setProvider("openrouter"),
    /Connect an OpenRouter API key/i,
  );
  assert.throws(
    () => connection.validateOpenAiApiKey(`sk-or-v1-${"x".repeat(40)}`),
    /Choose the OpenRouter provider/i,
  );

  const status = await connection.configureOpenRouterProvider({
    apiKey: `sk-or-v1-${"x".repeat(40)}`,
  });

  assert.equal(requests.length, 1);
  assert.equal(requests[0].url, "https://openrouter.ai/api/v1/key");
  assert.equal(requests[0].options.headers.Accept, "application/json");
  assert.equal(
    requests[0].options.headers.Authorization.startsWith("Bearer sk-or-v1-"),
    true,
  );
  assert.equal(status.connection.mode, "openrouter");
  assert.equal(status.connection.route, "openrouter-api-key");
  assert.equal(status.connection.provider, "openrouter");
  assert.equal(status.connection.model, "stealth/ox-alpha");
  assert.equal(
    status.providers.find((item) => item.id === "openrouter").signedIn,
    true,
  );
  assert.equal(status.account.name, "OpenRouter API key");
  assert.equal(status.preferences.catalog.models[0].id, "stealth/ox-alpha");
  assert.deepEqual(status.preferences.catalog.reasoningEfforts, [
    "low",
    "high",
    "max",
  ]);
  assert.equal(status.preferences.catalog.fastMode.supported, false);

  const runtime = connection.getConnection();
  assert.equal(runtime.baseUrl, "https://openrouter.ai/api/v1");
  assert.match(runtime.apiKey, /^sk-or-v1-/);

  connection.setProvider("codex");
  const restored = connection.setProvider("openrouter");
  assert.equal(restored.connection.mode, "openrouter");
  assert.equal(restored.connection.model, "stealth/ox-alpha");

  const persisted = JSON.parse(
    fs.readFileSync(path.join(stateRoot, "connection.json"), "utf8"),
  );
  assert.match(persisted.protectedOpenRouterApiKey, /^[A-Za-z0-9+/=]+$/);
  assert.doesNotMatch(JSON.stringify(persisted), /sk-or-v1-/);
});

test("OpenRouter verification failure keeps the previous provider selected", async (t) => {
  const { connection } = environment(t);
  let attempts = 0;
  global.fetch = async () => {
    attempts += 1;
    return new Response(JSON.stringify({ error: { message: "No auth" } }), {
      status: 401,
      headers: { "Content-Type": "application/json" },
    });
  };

  await assert.rejects(
    () =>
      connection.configureOpenRouterProvider({
        apiKey: `sk-or-v1-${"x".repeat(40)}`,
      }),
    /rejected this key \(401\)/i,
  );
  assert.equal(attempts, 1);
  assert.equal(
    fs.existsSync(
      path.join(process.env.CODEX_BOT_STATE_ROOT, "connection.json"),
    ),
    false,
  );
});

test("OpenRouter has a distinct, accessible provider-key experience", () => {
  const renderer = fs.readFileSync(rendererPath, "utf8");
  assert.match(
    renderer,
    /provider\.loginKind === "api-key"[\s\S]*"Add API key"/,
  );
  assert.match(
    renderer,
    /const openRouterActive = connection\.mode === "openrouter"/,
  );
  assert.match(
    renderer,
    /openRouterActive[\s\S]*"OpenRouter API key connected"/,
  );
  assert.match(renderer, /data-codex-provider-inline-logo/);
  assert.match(renderer, /aria-describedby="codex-openrouter-help"/);
  assert.match(renderer, /Verify & use Ox Alpha/);
  assert.match(renderer, /\.codex-openrouter-form\[hidden\]/);
  assert.match(renderer, /\.codex-openrouter-form input/);
});
