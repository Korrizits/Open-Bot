"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { stageOffline } = require("../offline-package.cjs");

function temporary(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "openbot offline "));
  t.after(() =>
    fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5 }),
  );
  return dir;
}

test("offline packaging rejects a corrupt cached archive before any download", async (t) => {
  const dir = temporary(t);
  fs.writeFileSync(path.join(dir, "runtime.zip"), "not a release");
  t.mock.method(globalThis, "fetch", () =>
    assert.fail("Unexpected network access"),
  );
  await assert.rejects(stageOffline(dir, dir), /runtime\.zip.*verification/);
  assert.deepEqual(fs.readdirSync(dir), ["runtime.zip"]);
});

test("a rejected download cannot poison the offline cache or stage binaries", async (t) => {
  const dir = temporary(t);
  t.mock.method(globalThis, "fetch", async (url, options) => {
    assert.match(
      url,
      /^https:\/\/github\.com\/ggml-org\/llama\.cpp\/releases\/download\/b13791\//,
    );
    assert.equal(options.credentials, "omit");
    const response = new Response("invalid");
    Object.defineProperty(response, "url", { value: url });
    return response;
  });
  await assert.rejects(stageOffline(dir, dir), /runtime\.zip.*verification/);
  assert.deepEqual(fs.readdirSync(dir), []);
});

test("offline packaging refuses to merge into a preexisting directory", async (t) => {
  const dir = temporary(t);
  fs.mkdirSync(path.join(dir, "Offline"));
  t.mock.method(globalThis, "fetch", () =>
    assert.fail("Unexpected network access"),
  );
  await assert.rejects(stageOffline(dir, dir), /already exists/);
});

test(
  "Windows offline package runs Qwen with only the approved files",
  {
    skip:
      process.platform !== "win32" ||
      process.env.OPENBOT_TEST_WIN_OFFLINE !== "1",
    timeout: 1800000,
  },
  async (t) => {
    const dir = temporary(t);
    await stageOffline(dir);
    const root = path.join(dir, "Offline");
    assert.deepEqual(
      fs.readdirSync(root).sort(),
      [
        "LICENSE-LLVM-OpenMP",
        "ModelLicenses.txt",
        "ggml-base.dll",
        "ggml-cpu-alderlake.dll",
        "ggml-cpu-haswell.dll",
        "ggml-cpu-x64.dll",
        "ggml.dll",
        "libomp.dll",
        "llama-common.dll",
        "llama-completion-impl.dll",
        "llama-completion.exe",
        "llama.dll",
        "qwen.gguf",
      ].sort(),
    );
    const licenses = fs.readFileSync(
      path.join(root, "ModelLicenses.txt"),
      "utf8",
    );
    assert.match(licenses, /llama\.cpp b13791/);
    assert.match(licenses, /Apache License for Qwen/);
    assert.doesNotMatch(licenses, /iPhone|1\.5B/);
    const prompt =
      "<|im_start|>user\nWhat is the capital of France? One word.<|im_end|>\n<|im_start|>assistant\n";
    const reply = execFileSync(
      path.join(root, "llama-completion.exe"),
      [
        "--offline",
        "-m",
        "qwen.gguf",
        "--no-display-prompt",
        "--no-conversation",
        "--no-warmup",
        "--log-verbosity",
        "1",
        "--simple-io",
        "-t",
        "2",
        "-c",
        "512",
        "-n",
        "8",
        "--temp",
        "0",
        "-p",
        prompt,
      ],
      {
        cwd: root,
        windowsHide: true,
        encoding: "utf8",
        timeout: 90000,
        env: {
          SystemRoot: process.env.SystemRoot,
          PATH: path.join(process.env.SystemRoot, "System32"),
          TEMP: dir,
          TMP: dir,
        },
      },
    );
    assert.match(reply, /\bParis\b/i);
  },
);
