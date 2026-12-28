"use strict";
const { randomUUID } = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");
const MAX = 8 * 1024 * 1024;
function mime(b) {
  if (b.subarray(0, 8).toString("hex") === "89504e470d0a1a0a")
    return "image/png";
  if (b.subarray(0, 3).toString("hex") === "ffd8ff") return "image/jpeg";
  if (
    b.toString("ascii", 0, 4) === "RIFF" &&
    b.toString("ascii", 8, 12) === "WEBP"
  )
    return "image/webp";
  if (b.length <= 300000 && !b.includes(0)) {
    try {
      new TextDecoder("utf8", { fatal: true }).decode(b);
      return "text/plain";
    } catch {}
  }
  return null;
}
class Files {
  constructor(dir) {
    this.dir = dir;
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  }
  stage(filename, bytes) {
    if (!(bytes instanceof Uint8Array) || !bytes.length)
      return { ok: false, reason: "empty" };
    if (bytes.length > MAX) return { ok: false, reason: "too-large" };
    const b = Buffer.from(bytes);
    if (!mime(b))
      return {
        ok: false,
        reason: "failed",
        notice:
          "Choose a UTF-8 text file under 300 KB, or a PNG, JPEG or WebP image under 8 MB.",
      };
    const name =
      path
        .basename(filename)
        .replace(/[^a-z0-9_.-]/gi, "_")
        .slice(-150) || "file";
    const key = randomUUID() + "-" + name;
    fs.writeFileSync(path.join(this.dir, key), b, { mode: 0o600, flag: "wx" });
    return { ok: true, path: key };
  }
  file(key) {
    if (typeof key !== "string" || !/^[a-f0-9-]{36}-[\w.-]{1,150}$/.test(key))
      throw Error("Invalid file reference.");
    const p = path.join(this.dir, key);
    const stat = fs.lstatSync(p);
    if (!stat.isFile() || stat.size > MAX) throw Error("Invalid attachment.");
    return p;
  }
  commit(keys) {
    if (!Array.isArray(keys) || !keys.length || keys.length > 10)
      throw Error("Attach up to ten files.");
    for (const k of keys) this.file(k);
    return keys;
  }
  discard(key) {
    try {
      fs.unlinkSync(this.file(key));
    } catch {}
  }
  read(key, text) {
    return fs.readFileSync(this.file(key), text ? "utf8" : null);
  }
  preview(key, mode, limit = MAX) {
    const data = this.read(key);
    const type = mime(data);
    const size = data.byteLength;
    const resolvedName = key.slice(37);
    if (mode === "media")
      return type?.startsWith("image/")
        ? {
            kind: "image",
            src: "data:" + type + ";base64," + data.toString("base64"),
          }
        : null;
    if (mode === "text")
      return type === "text/plain"
        ? { kind: "text", text: data.toString(), truncated: false, bytes: size }
        : { kind: "binary", bytes: size };
    if (Number.isFinite(limit) && size > limit)
      return { kind: "too-large", size, resolvedName };
    return { kind: "bytes", bytes: data, size, resolvedName };
  }
  prepare(keys, prompt) {
    const images = [],
      texts = [];
    let size = 0;
    for (const k of this.commit(keys)) {
      const p = this.file(k),
        b = fs.readFileSync(p),
        type = mime(b);
      size += b.length;
      if (!type || size > 16 * 1024 * 1024)
        throw Error("The combined attachments exceed the supported size.");
      if (type === "text/plain")
        texts.push("Attached file: " + k.slice(37) + "\n" + b.toString());
      else images.push({ mime: type, path: p });
    }
    return {
      attachmentPaths: keys,
      attachmentSizes: keys.map((k) => fs.statSync(this.file(k)).size),
      attachmentNames: keys.map((k) => k.slice(37)),
      images,
      context: [prompt, ...texts].join("\n\n"),
    };
  }
}
module.exports = { Files };
