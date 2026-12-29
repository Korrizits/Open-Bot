"use strict";
const { randomUUID } = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");
const runHelper = require("node:util").promisify(
  require("node:child_process").execFile,
);
const office = require("./office/read.cjs");
const MAX = 8 * 1024 * 1024;
function mime(b, name) {
  if (office.kind(name)) {
    return b.subarray(0, 4).toString("hex") === "504b0304"
      ? "application/office"
      : null;
  }
  if (b.subarray(0, 5).toString() === "%PDF-") return "application/pdf";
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
  constructor(dir, pdfHelper) {
    this.dir = dir;
    this.pdfHelper = pdfHelper;
    this.documents = path.join(dir, ".documents");
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  }
  stage(filename, bytes) {
    if (!(bytes instanceof Uint8Array) || !bytes.length)
      return { ok: false, reason: "empty" };
    if (bytes.length > MAX) return { ok: false, reason: "too-large" };
    const b = Buffer.from(bytes);
    const type = mime(b, filename);
    if (!type || (/\.pdf$/i.test(filename) && type !== "application/pdf"))
      return {
        ok: false,
        reason: "failed",
        notice:
          "Choose UTF-8 text under 300 KB, or a readable PDF, DOCX, XLSX, PPTX, PNG, JPEG or WebP under 8 MB.",
      };
    const name =
      path
        .basename(filename)
        .replace(/[^a-z0-9_.-]/gi, "_")
        .slice(-150) || "file";
    const key = randomUUID() + "-" + name;
    if (type === "application/pdf" || type === "application/office")
      return this.stageDocument(key, b, type === "application/pdf");
    fs.writeFileSync(path.join(this.dir, key), b, { mode: 0o600, flag: "wx" });
    return { ok: true, path: key };
  }
  async extractPdf(bytes) {
    if (typeof this.pdfHelper === "function") return this.pdfHelper(bytes);
    const job = runHelper(this.pdfHelper, [], {
      env: {},
      encoding: "utf8",
      timeout: 15000,
      maxBuffer: 2 * 1024 * 1024,
    });
    job.child.stdin.on("error", () => {});
    job.child.stdin.end(bytes);
    return JSON.parse((await job).stdout);
  }
  async stageDocument(key, bytes, pdf) {
    const extracted = path.join(this.documents, key);
    let saved = false;
    try {
      const { text, problem } = pdf
        ? await this.extractPdf(bytes)
        : { text: await office.extract(key, bytes) };
      if (problem) return { ok: false, reason: "failed", notice: problem };
      if (
        typeof text !== "string" ||
        !text.trim() ||
        Buffer.byteLength(text) > 300000
      )
        throw Error("Invalid document text.");
      fs.mkdirSync(this.documents, { recursive: true, mode: 0o700 });
      fs.writeFileSync(extracted, text, { mode: 0o600, flag: "wx" });
      saved = true;
      fs.writeFileSync(path.join(this.dir, key), bytes, {
        mode: 0o600,
        flag: "wx",
      });
      return { ok: true, path: key };
    } catch {
      if (saved) fs.rmSync(extracted, { force: true });
      return {
        ok: false,
        reason: "failed",
        notice: pdf
          ? "Couldn’t read this PDF. Try a smaller document with selectable text."
          : "Couldn’t read this Office file. Try a smaller file with visible text and no password.",
      };
    }
  }
  documentText(key) {
    this.file(key);
    const p = path.join(this.documents, key);
    const info = fs.lstatSync(p, { throwIfNoEntry: false });
    if (!info?.isFile() || info.size > 300000)
      throw Error(
        (office.kind(key) ? "Office" : "PDF") +
          " text unavailable. Attach the document again.",
      );
    return fs.readFileSync(p, "utf8");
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
    if (!Array.isArray(keys) || !keys.length || keys.length > 20)
      throw Error("Attach up to twenty files.");
    for (const k of keys) this.file(k);
    return keys;
  }
  discard(key) {
    try {
      fs.unlinkSync(this.file(key));
      fs.rmSync(path.join(this.documents, key), { force: true });
    } catch {}
  }
  read(key, text) {
    return fs.readFileSync(this.file(key), text ? "utf8" : null);
  }
  preview(key, mode, limit = MAX) {
    const data = this.read(key);
    const type = mime(data, key);
    const size = data.byteLength;
    const resolvedName = key.slice(37);
    if (
      mode === "text" &&
      (type === "application/pdf" || type === "application/office")
    )
      return {
        kind: "text",
        text: this.documentText(key),
        truncated: false,
        bytes: size,
      };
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
        type = mime(b, k);
      size += b.length;
      if (!type || size > 16 * 1024 * 1024)
        throw Error("The combined attachments exceed the supported size.");
      if (
        type === "text/plain" ||
        type === "application/pdf" ||
        type === "application/office"
      )
        texts.push(
          "Attached file: " +
            k.slice(37) +
            "\n" +
            (type === "text/plain" ? b.toString() : this.documentText(k)),
        );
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
module.exports = { Files, mime };
