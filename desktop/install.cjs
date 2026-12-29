"use strict";
const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { productName } = require("./package.json");

function verify(app) {
  if (!fs.lstatSync(app).isDirectory())
    throw Error("Expected an app bundle, not an alias.");
  execFileSync(
    "/usr/bin/codesign",
    [
      "--verify",
      "--deep",
      "--strict",
      '-R=identifier "com.korrizits.openbot"',
      app,
    ],
    { stdio: "inherit" },
  );
}

function install() {
  if (process.platform !== "darwin" || process.arch !== "arm64")
    throw Error("This installer requires an Apple Silicon Mac.");
  const name = productName + ".app";
  const source = path.resolve(__dirname, "../build/desktop", name);
  const dest = path.join(os.homedir(), "Applications");
  const out = path.join(dest, name);
  if (!fs.existsSync(source))
    throw Error("Build the application first with npm run desktop:build.");
  verify(source);
  fs.mkdirSync(dest, { recursive: true });
  const exists = fs.lstatSync(out, { throwIfNoEntry: false });
  if (exists) {
    verify(out);
    if (!process.argv.includes("--replace"))
      throw Error(
        "Open Bot is already installed. Quit the app and run npm run desktop:install -- --replace to update it.",
      );
    const processes = execFileSync("/bin/ps", ["-A", "-o", "comm="], {
      encoding: "utf8",
    });
    if (processes.split("\n").some((line) => line.trim().startsWith(out + "/")))
      throw Error("Quit the installed Open Bot before replacing it.");
  }
  const stage = fs.mkdtempSync(path.join(dest, ".open-bot-install-"));
  const next = path.join(stage, name);
  const prev = path.join(stage, "previous.app");
  try {
    execFileSync("/usr/bin/ditto", [source, next], { stdio: "inherit" });
    verify(next);
    if (exists) fs.renameSync(out, prev);
    try {
      fs.renameSync(next, out);
      verify(out);
    } catch (error) {
      if (!fs.existsSync(next) && fs.existsSync(out)) fs.renameSync(out, next);
      if (fs.existsSync(prev)) fs.renameSync(prev, out);
      throw error;
    }
    if (exists) fs.rmSync(prev, { recursive: true });
    console.log("Installed and verified " + out);
  } finally {
    // If even rollback fails, leave the old application intact for recovery.
    if (!fs.existsSync(prev))
      fs.rmSync(stage, { recursive: true, force: true });
    else console.warn("Previous application retained at " + prev);
  }
}
try {
  install();
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
