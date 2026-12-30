"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { hash } = require("node:crypto");
const { execFileSync } = require("node:child_process");

// Reviewed upstream archives. Build machines fetch these once. No download,
// shell, or separately installed proxy is required on the user's device.
const version = "8.1.41";
const targets = {
  win32: {
    name: "CLIProxyAPI_" + version + "_windows_amd64.zip",
    archive: "d343e7db6ad692ca459605f6c85c46688a322904bae05bc75089ac0815915798",
    binary: "cli-proxy-api.exe",
    executable:
      "8e54dde2292aac6ab70b31dd664b04f5e22932a87a5ece1a862c471030cb5073",
    license: "93df585e5fa07ead6d47a3ab2dbdf0255782a39fe830022c0274a70394223cc8",
  },
  darwin: {
    name: "CLIProxyAPI_" + version + "_darwin_aarch64.tar.gz",
    archive: "983718fc1c2abf39697fa1490a657f0ae5260028c3165d6fa8a11a6cf2fcc9fb",
    binary: "cli-proxy-api",
    executable:
      "afafdf6f4ff2e4d62e554a90cb06b5d9e163091df40233327f1c9b37673c32b9",
    license: "879792e89cf1bdd6a8d446033ec87e30496f97dcafc4656dc53f641509b346a6",
  },
};

function verify(file, digest) {
  if (
    !fs.lstatSync(file).isFile() ||
    hash("sha256", fs.readFileSync(file)) !== digest
  )
    throw Error("CLIProxyAPI verification failed for " + path.basename(file));
}

function verifyProxy(resources, platform, signed = false) {
  const target = targets[platform];
  const dir = path.join(resources, "cliproxy");
  const binary = path.join(dir, target.binary);
  const files = fs.readdirSync(dir);
  if (
    files.length !== 2 ||
    !files.includes("LICENSE") ||
    !files.includes(target.binary) ||
    !fs.lstatSync(binary).isFile()
  )
    throw Error("Unexpected CLIProxyAPI inventory.");
  verify(path.join(dir, "LICENSE"), target.license);
  // Mac signing changes the binary. The DMG verifier checks the signed
  // bundle against the staged app and validates its code signature.
  if (!signed || platform !== "darwin") verify(binary, target.executable);
}

function stageProxy(
  resources,
  platform,
  cache = path.join(__dirname, "../build/cliproxy-" + version),
) {
  if (!Object.hasOwn(targets, platform))
    throw Error("Unsupported CLIProxyAPI platform.");
  const target = targets[platform];
  const archive = path.join(cache, target.name);
  if (!fs.existsSync(archive)) {
    fs.mkdirSync(cache, { recursive: true });
    const tmp = fs.mkdtempSync(path.join(cache, "download-"));
    try {
      const file = path.join(tmp, target.name);
      execFileSync(
        process.platform === "win32" ? "curl.exe" : "/usr/bin/curl",
        [
          "-q",
          "--proto",
          "=https",
          "-fsSL",
          "--retry",
          "3",
          "--max-time",
          "300",
          "-o",
          file,
          "https://github.com/router-for-me/CLIProxyAPI/releases/download/v" +
            version +
            "/" +
            target.name,
        ],
      );
      verify(file, target.archive);
      fs.renameSync(file, archive);
    } finally {
      fs.rmSync(tmp, { recursive: true, force: true });
    }
  }
  verify(archive, target.archive);
  const dir = path.join(resources, "cliproxy");
  fs.mkdirSync(dir);
  execFileSync(process.platform === "win32" ? "tar.exe" : "/usr/bin/tar", [
    "-xf",
    archive,
    "-C",
    dir,
    target.binary,
    "LICENSE",
  ]);
  verifyProxy(resources, platform);
  if (platform === "darwin") fs.chmodSync(path.join(dir, target.binary), 0o755);
}
module.exports = { stageProxy, verifyProxy, targets };
