"use strict";
// Optional, explicit build-time path for a Mac without the reviewed app installed.
// Never invoked on app startup or by the default local build.
const fs = require("node:fs");
const path = require("node:path");
const { createHash } = require("node:crypto");
const { execFileSync } = require("node:child_process");
const { prepare, target } = require("./prepare.cjs");
const source = Object.freeze({
  url: "https://downloads.cursor.com/grokbot/stable/darwin-arm64/1.16.0/Grok_Bot_1.16.0.dmg",
  size: 188207830,
  digest: "8d7e200e2ea8fbc39f49432053ed5cc62378cd805fa07ec985b92617afe5d1b1",
});

async function verifyImage(file) {
  if (fs.statSync(file).size !== source.size)
    throw Error("The vendor disk image has an unexpected size.");
  const hash = createHash("sha256");
  for await (const chunk of fs.createReadStream(file)) hash.update(chunk);
  if (hash.digest("hex") !== source.digest)
    throw Error("The vendor disk image failed its SHA-256 check.");
}

async function prepareFromVendor() {
  if (process.platform !== "darwin" || process.arch !== "arm64")
    throw Error("This build requires an Apple Silicon Mac.");
  fs.mkdirSync(target, { recursive: true, mode: 0o700 });
  const scratch = fs.mkdtempSync(path.join(target, "download-"));
  const image = path.join(scratch, "source.dmg");
  const mount = path.join(scratch, "mount");
  let attached = false;
  try {
    fs.mkdirSync(mount);
    console.log(
      "Downloading the pinned Apple Silicon disk image from downloads.cursor.com for this private build.",
    );
    execFileSync(
      "/usr/bin/curl",
      [
        "-q",
        "--fail",
        "--silent",
        "--show-error",
        "--proto",
        "=https",
        "--max-time",
        "300",
        "--max-filesize",
        String(source.size),
        "--output",
        image,
        source.url,
      ],
      { stdio: "inherit" },
    );
    await verifyImage(image);
    const cmd = (...args) =>
      execFileSync("/usr/bin/hdiutil", args, {
        stdio: ["ignore", "pipe", "inherit"],
      });
    cmd("attach", "-readonly", "-nobrowse", "-mountpoint", mount, image);
    attached = true;
    try {
      prepare(path.join(mount, "Grok Bot.app"));
    } finally {
      cmd("detach", mount);
      attached = false;
    }
  } finally {
    if (
      !attached &&
      (!fs.existsSync(mount) ||
        fs.statSync(mount).dev === fs.statSync(scratch).dev)
    )
      fs.rmSync(scratch, { recursive: true, force: true });
    else
      console.warn(
        "The disk image is still mounted at " + mount + ". Eject it in Finder.",
      );
  }
}
module.exports = { prepareFromVendor, verifyImage, source };
