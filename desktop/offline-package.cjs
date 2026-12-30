"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { hash } = require("node:crypto");
const { pipeline } = require("node:stream/promises");
const { fromBufferPromise } = require("yauzl");
const { sha } = require("./verify-release.cjs");

const runtime = {
  name: "runtime.zip",
  url: "https://github.com/ggml-org/llama.cpp/releases/download/b13791/llama-b13791-bin-win-cpu-x64.zip",
  bytes: 27819774,
  digest: "6a8ebb9ff26303a1d1516026c5b41f7d6db43658968a5edc743eacb748d2baf4",
};
const model = {
  name: "qwen.gguf",
  url: "https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/9217f5db79a29953eb74d5343926648285ec7e67/qwen2.5-0.5b-instruct-q4_k_m.gguf",
  bytes: 491400032,
  digest: "74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db",
};

// CPU dispatch loads one of these backends at runtime. Keep a baseline x64
// option and never copy other tools, RPC plugins or files from the cache.
const files = [
  "llama-completion.exe",
  "llama-completion-impl.dll",
  "llama-common.dll",
  "llama.dll",
  "ggml.dll",
  "ggml-base.dll",
  "ggml-cpu-x64.dll",
  "ggml-cpu-haswell.dll",
  "ggml-cpu-alderlake.dll",
  "libomp.dll",
  "LICENSE-LLVM-OpenMP",
];

function verify(file, pin) {
  if (fs.lstatSync(file).size !== pin.bytes || sha(file) !== pin.digest)
    throw Error(
      pin.name + " failed verification. Check the offline build cache.",
    );
}

async function acquire(cache, pin) {
  const file = path.join(cache, pin.name);
  if (fs.existsSync(file)) {
    verify(file, pin);
    return file;
  }
  const work = fs.mkdtempSync(path.join(cache, "download-"));
  try {
    const local = path.join(work, pin.name);
    const response = await fetch(pin.url, {
      credentials: "omit",
      signal: AbortSignal.timeout(1200000),
    });
    if (!response.ok || !response.url.startsWith("https://"))
      throw Error("Could not fetch the pinned " + pin.name);
    await pipeline(
      response.body,
      async function* (chunks) {
        let received = 0;
        for await (const chunk of chunks) {
          received += chunk.byteLength;
          if (received > pin.bytes)
            throw Error(pin.name + " exceeded its size limit.");
          yield chunk;
        }
      },
      fs.createWriteStream(local, { flags: "wx" }),
    );
    verify(local, pin);
    fs.renameSync(local, file);
    return file;
  } finally {
    fs.rmSync(work, { recursive: true, force: true });
  }
}

function licenses() {
  // Reuse the reviewed ggml notices and Apache text, excluding the optional
  // phone-only download. Refuse to silently lose them if the source changes.
  const text = fs.readFileSync(
    path.join(__dirname, "../ios/OpenBot/ModelLicenses.txt"),
    "utf8",
  );
  const start = text.indexOf("Qwen2.5-0.5B-Instruct Q4_K_M");
  const optional = text.indexOf("Optional Qwen2.5-1.5B");
  const llama = text.indexOf("llama.cpp b13791");
  if (
    start < 0 ||
    optional <= start ||
    llama <= optional ||
    !text.includes("Apache License for Qwen")
  )
    throw Error("Check the bundled model and runtime notices.");
  return text.slice(start, optional) + text.slice(llama);
}

async function stageOffline(
  resources,
  cache = path.join(__dirname, "../build/desktop-offline"),
) {
  const out = path.join(resources, "Offline");
  if (fs.existsSync(out))
    throw Error("Offline resource directory already exists.");
  fs.mkdirSync(cache, { recursive: true });
  const archive = await acquire(cache, runtime);
  const weights = await acquire(cache, model);
  const work = fs.mkdtempSync(path.join(resources, "offline-"));
  try {
    // Verify exactly what we unpack, even if a shared cache changed while
    // the model downloaded.
    const bytes = fs.readFileSync(archive);
    if (hash("sha256", bytes) !== runtime.digest)
      throw Error("Offline runtime changed during staging.");
    const zip = await fromBufferPromise(bytes, { strictFileNames: true });
    const missing = new Set(files);
    for await (const entry of zip.eachEntry()) {
      if (!missing.delete(entry.fileName)) continue;
      await pipeline(
        await zip.openReadStreamPromise(entry),
        fs.createWriteStream(path.join(work, entry.fileName), { flags: "wx" }),
      );
    }
    if (missing.size)
      throw Error("Missing offline files: " + [...missing].join(", "));
    fs.writeFileSync(path.join(work, "ModelLicenses.txt"), licenses());
    const copy = path.join(work, model.name);
    fs.copyFileSync(weights, copy);
    verify(copy, model);
    fs.renameSync(work, out);
  } finally {
    fs.rmSync(work, { recursive: true, force: true });
  }
}

module.exports = { stageOffline };
