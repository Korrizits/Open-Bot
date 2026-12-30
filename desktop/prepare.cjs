"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { createHash } = require("node:crypto");
const asar = require("@electron/asar");

const { mac } = require("./compatibility.cjs");
const { rendererFiles, writeFiles, writeBridge } = require("./renderer.cjs");
const reviewed = Object.freeze({
  [mac.version]: mac.archive,
  "1.16.0": "228b8704aa03ca214c8b8b4734b1c2a99386ea37f3cd99e09f23b44f66bd0cce",
  "1.15.1": "51f476c6c6733b78353c9701fe4b2364f2fb8f25ca3f59c2bd09dcba2a602e60",
});
function verifyArchive(version, hash) {
  if (!Object.hasOwn(reviewed, version) || reviewed[version] !== hash)
    throw Error(
      "Unrecognized Grok Bot version or archive. Supported versions include " +
        Object.keys(reviewed).join(" and ") +
        ". The existing interface was left in place.",
    );
}
const target = path.resolve(__dirname, "../build/desktop");
function prepare(source = "/Applications/Grok Bot.app") {
  if (process.platform !== "darwin" || process.arch !== "arm64")
    throw Error("Building this desktop target requires an Apple Silicon Mac.");
  source = path.resolve(source);
  const archive = path.join(source, "Contents/Resources/app.asar");
  if (!fs.existsSync(archive))
    throw Error(
      "Select a supported Grok Bot app with GROK_BOT_APP. See desktop/README.md.",
    );
  execFileSync("codesign", [
    "--verify",
    "--deep",
    "--strict",
    '-R=identifier "com.anysphere.sand" and anchor apple generic and certificate leaf[subject.OU] = "DCNK4UB866"',
    source,
  ]);
  const version = execFileSync(
    "plutil",
    [
      "-extract",
      "CFBundleShortVersionString",
      "raw",
      path.join(source, "Contents/Info.plist"),
    ],
    { encoding: "utf8" },
  ).trim();
  fs.mkdirSync(target, { recursive: true, mode: 0o700 });
  const work = fs.mkdtempSync(path.join(target, "prepare-"));
  const tmp = path.join(work, "ui");
  try {
    // Hash and extract the same private snapshot, even if the source updates.
    const file = path.join(work, "source.asar");
    fs.copyFileSync(archive, file, fs.constants.COPYFILE_FICLONE);
    const hash = createHash("sha256")
      .update(fs.readFileSync(file))
      .digest("hex");
    verifyArchive(version, hash);
    const files = rendererFiles(file, asar);
    writeFiles(tmp, files);
    writeBridge(tmp, files.get("source.cjs"), { version, hash });
    const current = path.join(target, "ui");
    const previous = path.join(work, "previous");
    if (fs.existsSync(current)) fs.renameSync(current, previous);
    try {
      fs.renameSync(tmp, current);
    } catch (error) {
      if (fs.existsSync(previous)) fs.renameSync(previous, current);
      throw error;
    }
  } finally {
    if (
      !fs.existsSync(path.join(work, "previous")) ||
      fs.existsSync(path.join(target, "ui"))
    )
      fs.rmSync(work, { recursive: true, force: true });
  }
  buildHelpers();
  console.log(
    "Prepared a private desktop build from Grok Bot " +
      version +
      ". Keep generated files local.",
  );
}
function buildHelpers() {
  fs.mkdirSync(target, { recursive: true, mode: 0o700 });
  for (const name of ["OnDevice", "Voice", "PDFText"])
    execFileSync(
      "xcrun",
      [
        "swiftc",
        "-parse-as-library",
        "-target",
        "arm64-apple-macos26.0",
        path.join(__dirname, "native", name + ".swift"),
        "-o",
        path.join(target, name),
      ],
      { stdio: "inherit" },
    );
}
if (require.main === module) prepare(process.env.GROK_BOT_APP);
module.exports = { buildHelpers, prepare, target, reviewed, verifyArchive };
