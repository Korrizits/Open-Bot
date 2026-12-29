"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { createHash } = require("node:crypto");
const asar = require("@electron/asar");

const reviewed = Object.freeze({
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
    // Only the desktop web UI and its sandbox API definitions are needed.
    // Never start a vendor executable, copy user data, or modify the supplied app.
    for (const item of asar.listPackage(file)) {
      const match = item.match(
        /^\/dist\/renderer\/(index\.html|assets\/[a-zA-Z0-9_.-]+\.(?:js|mjs|css|woff2|png|svg|webp|jpg|wasm))$/,
      );
      if (!match) continue;
      const out = path.join(tmp, match[1]);
      fs.mkdirSync(path.dirname(out), { recursive: true });
      fs.writeFileSync(out, asar.extractFile(file, item.slice(1)));
    }
    const api = asar
      .extractFile(file, "dist/electron-preload/preload.cjs")
      .toString();
    const edges = Array.from(
      api.matchAll(/\w+\("([\w-]+)",!0,(\["[^\]]+\])/g),
      ([, edge, defs]) => [
        edge,
        JSON.parse(defs).filter((x) => typeof x === "string"),
      ],
    );
    if (
      !edges.find(
        ([name, defs]) => name === "main" && defs.includes("getThemeState"),
      ) ||
      !fs.existsSync(path.join(tmp, "index.html"))
    )
      throw Error("Incomplete renderer.");
    fs.writeFileSync(path.join(tmp, "channels.json"), JSON.stringify(edges));
    fs.writeFileSync(
      path.join(tmp, "interface.json"),
      JSON.stringify({ version, hash }),
    );
    // Route only bytes from a File the renderer already possesses. No arbitrary host path IPC.
    const stage = "stageAttachmentFile:(c,h)=>xn(m,c,h)";
    if (!api.includes(stage)) throw Error("Unknown attachment contract.");
    fs.writeFileSync(
      path.join(tmp, "preload.cjs"),
      api.replace(
        stage,
        "stageAttachmentFile:async(c,h)=>h instanceof Blob && h.size<=8388608?m.stageBytes(c,new Uint8Array(await h.arrayBuffer())):{ok:false,reason:'too-large'}",
      ) +
        "\n;" +
        fs.readFileSync(path.join(__dirname, "controls.js"), "utf8"),
    );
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
  console.log(
    "Prepared a private desktop build from Grok Bot " +
      version +
      ". Keep generated files local.",
  );
}
if (require.main === module) prepare(process.env.GROK_BOT_APP);
module.exports = { prepare, target, reviewed, verifyArchive };
