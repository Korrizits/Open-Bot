"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { createHash } = require("node:crypto");

const asset = /^[a-zA-Z0-9_.-]+\.(?:js|mjs|css|woff2|png|svg|webp|jpg|wasm)$/;
const preloadPath = "dist/electron-preload/preload.cjs";
const web = "dist/renderer/";
// Electron exposes ASAR entries via fs. The CLI adapter uses @electron/asar
// so preparing a build never imports or runs any code from the supplied app.
function rendererFiles(archive, asar) {
  const names = asar
    ? asar
        .listPackage(archive)
        .map((n) => n.replaceAll("\\", "/"))
        .filter((n) => n.startsWith("/" + web + "assets/"))
        .map((n) => n.slice(("/" + web + "assets/").length))
    : fs.readdirSync(path.join(archive, web, "assets"));
  const files = new Map();
  const read = (file) =>
    asar
      ? asar.extractFile(archive, path.normalize(file))
      : fs.readFileSync(path.join(archive, file));
  for (const name of names.filter((x) => asset.test(x)).sort())
    files.set("assets/" + name, read(web + "assets/" + name));
  files.set("index.html", read(web + "index.html"));
  files.set("source.cjs", read(preloadPath));
  if (files.size < 3) throw Error("Incomplete desktop interface.");
  return files;
}
function digest(files) {
  const hash = createHash("sha256");
  for (const [key, bytes] of files) {
    hash.update(key + "\0" + bytes.length + "\0");
    hash.update(bytes);
  }
  return hash.digest("hex");
}
function writeFiles(directory, files, { cache = false } = {}) {
  fs.mkdirSync(path.join(directory, "assets"), {
    recursive: true,
    mode: 0o700,
  });
  for (const [name, bytes] of files) {
    if (name === "source.cjs" && !cache) continue;
    fs.writeFileSync(path.join(directory, name), bytes, {
      flag: "wx",
      mode: 0o600,
    });
  }
}
// Check the exact set of permitted regular files. A cache is disposable,
// never an authority on which digest or IPC methods to trust.
function verifiedCache(dir, target) {
  const stat = (file) => fs.lstatSync(file);
  if (
    !stat(dir).isDirectory() ||
    !stat(path.join(dir, "assets")).isDirectory() ||
    fs.readdirSync(dir).sort().join("/") !== "assets/index.html/source.cjs"
  )
    throw Error("The interface cache is incomplete.");
  const names = fs.readdirSync(path.join(dir, "assets")).sort();
  if (names.length > 2400 || names.some((x) => !asset.test(x)))
    throw Error("Unexpected interface file.");
  let total = 0;
  const files = new Map();
  for (const name of [
    ...names.map((n) => "assets/" + n),
    "index.html",
    "source.cjs",
  ]) {
    const file = path.join(dir, name);
    const info = stat(file);
    total += info.size;
    if (!info.isFile() || total > 128 * 1024 * 1024)
      throw Error("Unexpected interface file.");
    files.set(name, fs.readFileSync(file));
  }
  if (digest(files) !== target.renderer)
    throw Error("The interface cache failed verification.");
  return files.get("source.cjs");
}
function writeBridge(out, source, { version, hash }) {
  const api = source.toString();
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
    )
  )
    throw Error("Incomplete renderer.");
  fs.writeFileSync(path.join(out, "channels.json"), JSON.stringify(edges));
  fs.writeFileSync(
    path.join(out, "interface.json"),
    JSON.stringify({ version, hash }),
  );
  // Route only bytes from a File the renderer already possesses. No arbitrary host path IPC.
  const stage = "stageAttachmentFile:(c,h)=>xn(m,c,h)";
  if (!api.includes(stage)) throw Error("Unknown attachment contract.");
  fs.writeFileSync(
    path.join(out, "preload.cjs"),
    api.replace(
      stage,
      "stageAttachmentFile:async(c,h)=>h instanceof Blob && h.size<=8388608?m.stageBytes(c,new Uint8Array(await h.arrayBuffer())):{ok:false,reason:'too-large'}",
    ) +
      "\n;" +
      fs.readFileSync(path.join(__dirname, "controls.js"), "utf8"),
  );
}
module.exports = {
  rendererFiles,
  digest,
  writeFiles,
  verifiedCache,
  writeBridge,
};
