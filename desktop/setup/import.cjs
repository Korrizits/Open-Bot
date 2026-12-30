"use strict";
const fs = process.versions.electron
  ? require("original-fs")
  : require("node:fs");
const path = require("node:path");
const { pipeline } = require("node:stream/promises");
const { createHash } = require("node:crypto");
const execute = require("node:util").promisify(
  require("node:child_process").execFile,
);
const {
  rendererFiles,
  digest,
  writeFiles,
  verifiedCache,
} = require("../renderer.cjs");

// Never execute a selected installer. Stream a private copy and verify all
// bytes before mounting a disk image or reading its embedded archive.
async function receive(
  input,
  destination,
  expected,
  signal,
  notify = () => {},
) {
  const hash = createHash("sha256");
  let received = 0,
    last = -1;
  await pipeline(
    input,
    async function* (source) {
      for await (const chunk of source) {
        received += chunk.length;
        if (received > expected.size)
          throw Error("The file exceeds the approved size.");
        hash.update(chunk);
        const now = Math.floor((received * 100) / expected.size);
        if (last !== now) notify((last = now));
        yield chunk;
      }
    },
    fs.createWriteStream(destination, { flags: "wx", mode: 0o600 }),
    { signal },
  );
  if (
    (expected.digest && hash.digest("hex") !== expected.digest) ||
    received !== expected.size
  )
    throw Error(
      "File verification failed. Choose the supported version or download a fresh copy.",
    );
}
async function localCopy(source, destination, expected, signal, progress) {
  const stat = await fs.promises.stat(source);
  if (
    !stat.isFile() ||
    (expected.size && stat.size !== expected.size) ||
    stat.size > 240000000 ||
    !stat.size
  )
    throw Error("This copy does not match the approved file size.");
  await receive(
    fs.createReadStream(source),
    destination,
    { ...expected, size: stat.size },
    signal,
    progress,
  );
}
async function download(target, destination, signal, progress) {
  const response = await fetch(target.url, {
    signal,
    redirect: "error",
    credentials: "omit",
    headers: { "accept-encoding": "identity" },
  });
  if (!response.ok || !response.body)
    throw Error(
      "Couldn’t download the selected version. Please try again or select a local copy.",
    );
  await receive(response.body, destination, target, signal, progress);
}
function run(binary, args, options = {}) {
  return execute(binary, args, {
    windowsHide: true,
    timeout: 90000,
    maxBuffer: 1024 * 1024,
    ...options,
  });
}
async function macArchive(bundle, destination, target, signal) {
  const source = path.join(bundle, "Contents/Resources/app.asar");
  await run(
    "/usr/bin/codesign",
    [
      "--verify",
      "--deep",
      "--strict",
      '-R=identifier "com.anysphere.sand" and anchor apple generic and certificate leaf[subject.OU] = "DCNK4UB866"',
      bundle,
    ],
    { signal },
  );
  await localCopy(source, destination, { digest: target.archive }, signal);
}
async function windowsArchive(installer, destination, target, signal, tarPath) {
  const { offset, size, digest } = target.payload;
  const payload = path.join(path.dirname(destination), "package.7z");
  await receive(
    fs.createReadStream(installer, { start: offset, end: offset + size - 1 }),
    payload,
    { size, digest },
    signal,
  );
  // Windows 10 (1803+) ships libarchive as tar.exe. Select one known member
  // from the verified archive into our empty staging directory.
  const cwd = path.dirname(destination);
  await run(
    tarPath || path.join(process.env.SystemRoot, "System32", "tar.exe"),
    ["-xf", payload, "resources/app.asar"],
    { cwd, signal },
  );
  await localCopy(
    path.join(cwd, "resources", "app.asar"),
    destination,
    { digest: target.archive },
    signal,
  );
}
function extractWindows(archive, stage, target, signal) {
  return new Promise((resolve, reject) => {
    const child = require("electron").utilityProcess.fork(
      path.join(__dirname, "extract.cjs"),
      [archive, stage, target.renderer],
      { serviceName: "Open Bot interface import" },
    );
    const stop = () => child.kill();
    signal.addEventListener("abort", stop, { once: true });
    child.once("exit", (code) => {
      signal.removeEventListener("abort", stop);
      if (signal.aborted) reject(signal.reason);
      else if (code === 0) resolve();
      else reject(Error("The desktop interface failed its integrity check."));
    });
  });
}
async function prepareCache({
  target,
  cache,
  source,
  signal,
  progress,
  asar,
  tarPath,
}) {
  const work = await fs.promises.mkdtemp(
    path.join(path.dirname(cache), "prepare-"),
  );
  const archive = path.join(work, "verified.asar");
  const mount = path.join(work, "volume");
  const installer = path.join(
    work,
    target.payload ? "setup.exe" : "source.dmg",
  );
  let mounted = false;
  try {
    const step = (label, percent) => progress?.({ label, percent });
    if (source && source.toLowerCase().endsWith(".app") && !target.payload) {
      step("Checking the app signature");
      await macArchive(source, archive, target, signal);
    } else if (
      source &&
      source.toLowerCase().endsWith(".asar") &&
      target.payload
    ) {
      await localCopy(
        source,
        archive,
        { digest: target.archive },
        signal,
        (n) => step("Verifying your copy", n),
      );
    } else {
      if (source)
        await localCopy(source, installer, target, signal, (n) =>
          step("Verifying your copy", n),
        );
      else {
        step("Contacting downloads.cursor.com");
        await download(target, installer, signal, (n) =>
          step("Downloading the desktop interface", n),
        );
      }
      signal.throwIfAborted();
      if (target.payload) {
        step("Reading the verified package");
        await windowsArchive(installer, archive, target, signal, tarPath);
      } else {
        step("Checking the app signature");
        fs.mkdirSync(mount, { mode: 0o700 });
        await run("/usr/bin/hdiutil", [
          "attach",
          "-readonly",
          "-nobrowse",
          "-mountpoint",
          mount,
          installer,
        ]);
        mounted = true;
        try {
          await macArchive(
            path.join(mount, "Grok Bot.app"),
            archive,
            target,
            signal,
          );
        } finally {
          await run("/usr/bin/hdiutil", ["detach", mount]);
          mounted = false;
        }
      }
    }
    signal.throwIfAborted();
    step("Preparing your workspace");
    const stage = path.join(work, "interface");
    if (process.platform === "win32" && process.versions.electron)
      await extractWindows(archive, stage, target, signal);
    else {
      const files = rendererFiles(archive, asar);
      if (digest(files) !== target.renderer)
        throw Error("The desktop interface failed its integrity check.");
      writeFiles(stage, files, { cache: true });
    }
    signal.throwIfAborted();
    const preload = verifiedCache(stage, target);
    const previous = path.join(work, "previous");
    if (fs.existsSync(cache)) fs.renameSync(cache, previous);
    try {
      fs.renameSync(stage, cache);
    } catch (error) {
      if (fs.existsSync(previous)) fs.renameSync(previous, cache);
      throw error;
    }
    return preload;
  } finally {
    if (
      !mounted &&
      (!fs.existsSync(mount) ||
        fs.statSync(mount).dev === fs.statSync(work).dev)
    )
      await fs.promises.rm(work, {
        recursive: true,
        force: true,
        maxRetries: 3,
        retryDelay: 150,
      });
  }
}
module.exports = { prepareCache, receive };
