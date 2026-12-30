"use strict";
const path = require("node:path");
const fs = require("node:fs");
const asar = require("@electron/asar");
const { createHash } = require("node:crypto");
const manifest = require("./package.json");
const common = [
  "main.cjs",
  "updates.cjs",
  "compatibility.cjs",
  "alerts.cjs",
  "models.cjs",
  "accounts.cjs",
  "offline.cjs",
  "coordinator.cjs",
  "chat.cjs",
  "library.cjs",
  "profiles.cjs",
  "results.cjs",
  "pictures.cjs",
  "office/print.cjs",
  "office/print.html",
  "office/print.css",
  "office/preload.cjs",
  "routines.cjs",
  "shell.cjs",
  "files.cjs",
  "pdf/main.cjs",
  "office/read.cjs",
  "office/write.cjs",
  "office/LICENSE-saxes",
  "store.cjs",
  "settings/index.html",
  "settings/preload.cjs",
  "settings/settings.js",
  "settings/style.css",
  "settings/workspace.js",
  "voice/index.html",
  "voice/main.cjs",
  "voice/preload.cjs",
  "voice/style.css",
  "voice/view.js",
  "browser/index.html",
  "browser/main.cjs",
  "browser/tasks.cjs",
  "browser/policy.cjs",
  "browser/preload.cjs",
  "browser/style.css",
  "browser/toolbar.js",
];
const installer = [
  "controls.js",
  "renderer.cjs",
  "setup/main.cjs",
  "setup/import.cjs",
  "setup/extract.cjs",
  "setup/preload.cjs",
  "setup/index.html",
  "setup/style.css",
  "setup/view.js",
];
function sources(setup) {
  const files = new Map(
    [...common, ...(setup ? installer : [])].map((key) => [
      key,
      path.join(__dirname, key),
    ]),
  );
  // These are the only third-party files loaded from the archive. Include
  // their notices, without shipping entire development dependency trees.
  const office = {
    yauzl: ["index.js", "fd-slicer.js", "crc32.js", "LICENSE"],
    yazl: ["index.js", "LICENSE"],
    pend: ["index.js", "LICENSE"],
    "buffer-crc32": ["dist/index.cjs", "LICENSE"],
    saxes: ["saxes.js"],
    xmlchars: [
      "xml/1.0/ed5.js",
      "xml/1.1/ed2.js",
      "xmlns/1.0/ed3.js",
      "LICENSE",
    ],
  };
  for (const [dependency, paths] of Object.entries(office)) {
    for (const name of ["package.json", ...paths]) {
      const key = "node_modules/" + dependency + "/" + name;
      files.set(key, path.join(__dirname, "..", key));
    }
  }
  files.set(
    "public-web-proxy.cjs",
    path.join(__dirname, "../src/browser-seats/public-web-proxy.cjs"),
  );
  if (setup)
    files.set(
      "setup/mark.svg",
      path.join(__dirname, "../assets/codex-bot.svg"),
    );
  return files;
}
function verifyPackage(archive, setup) {
  const files = sources(setup);
  const expected = new Set(["package.json", ...files.keys()]);
  for (const entry of asar.listPackage(archive)) {
    const name = entry.replaceAll("\\", "/").replace(/^\//, "");
    // ASAR traverses nested directories using the host path separator.
    const member = path.normalize(name);
    const info = asar.statFile(archive, member, false);
    if (info.files) continue;
    if (info.link || info.unpacked || !expected.delete(name))
      throw Error("Unexpected file in package: " + name);
    const bytes = asar.extractFile(archive, member);
    if (name === "package.json") {
      const m = JSON.parse(bytes);
      if (
        m.version !== manifest.version ||
        m.setup !== setup ||
        m.main !== manifest.main
      )
        throw Error("Unexpected package manifest.");
    } else if (!fs.readFileSync(files.get(name)).equals(bytes))
      throw Error("Unexpected packaged contents: " + name);
  }
  if (expected.size) throw Error("Incomplete package.");
}
async function packageApp(src, resources, setup) {
  const { name, version, main, license, productName } = manifest;
  fs.mkdirSync(src);
  fs.writeFileSync(
    path.join(src, "package.json"),
    JSON.stringify({ name, productName, version, main, license, setup }),
  );
  for (const [file, from] of sources(setup)) {
    if (!fs.lstatSync(from).isFile())
      throw Error("Expected a regular source file: " + file);
    const to = path.join(src, file);
    fs.mkdirSync(path.dirname(to), { recursive: true });
    fs.copyFileSync(from, to, fs.constants.COPYFILE_EXCL);
  }
  const archive = path.join(resources, "app.asar");
  await asar.createPackage(src, archive);
  verifyPackage(archive, setup);
  for (const file of ["NOTICE.md", "LICENSE"])
    fs.copyFileSync(
      path.join(__dirname, "..", file),
      path.join(resources, file),
    );
  return createHash("sha256")
    .update(asar.getRawHeader(archive).headerString)
    .digest("hex");
}
// Keep archive-only tests independent of the platform-specific downloads.
async function packageDesktop(src, resources, setup) {
  const digest = await packageApp(src, resources, setup);
  require("./cliproxy-package.cjs").stageProxy(resources, process.platform);
  return digest;
}
module.exports = { packageApp, packageDesktop, verifyPackage };
