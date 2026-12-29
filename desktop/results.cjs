"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { documentBytes, spreadsheetBytes } = require("./office/write.cjs");
const formats = Object.freeze({
  md: "Markdown",
  txt: "Plain text",
  docx: "Word document",
  pdf: "PDF document",
  xlsx: "Excel table",
});
const aliases = {
  markdown: "md",
  text: "txt",
  word: "docx",
  "word document": "docx",
  excel: "xlsx",
  "excel spreadsheet": "xlsx",
  spreadsheet: "xlsx",
};
function saveRequest(text) {
  const match =
    /^(?:\/save|(?:please\s+)?(?:save|export)\s+(?:(?:the|your|this)\s+)?(?:last\s+)?(?:reply|response|answer))(?:\s+(?:(?:as|to)\s+)?(?:an?\s+)?(.{1,120}?))?[.!]?$/i.exec(
      text.trim(),
    );
  if (!match) return null;
  const target = match[1]?.trim() || "md";
  const lower = target.toLowerCase();
  if (Object.hasOwn(aliases, lower)) return { format: aliases[lower] };
  if (Object.hasOwn(formats, lower)) return { format: lower };
  const ext = path.extname(lower).slice(1);
  return Object.hasOwn(formats, ext)
    ? { format: ext, filename: target.slice(0, -ext.length - 1) }
    : null;
}
function stem(name) {
  const cleaned = String(name || "")
    .normalize("NFC")
    .replace(/[^\p{L}\p{N} _-]/gu, "_")
    .trim()
    .slice(0, 80);
  if (!cleaned || /^(?:con|prn|aux|nul|com[0-9]|lpt[0-9])$/i.test(cleaned))
    return "Reply";
  return cleaned;
}
const complete =
  "json_extract(body,'$.role')='assistant' AND length(trim(json_extract(body,'$.content')))>0 AND coalesce(json_extract(body,'$.isStreaming'),0)=0 AND coalesce(json_extract(body,'$.interrupted'),0)=0 AND coalesce(json_extract(body,'$.localOnly'),0)=0";
function recent(store, id) {
  const bot = store.bot(id);
  const replies = store.db
    .prepare(
      "SELECT id, json_extract(body,'$.senderName') AS sender, json_extract(body,'$.timestampMs') AS time, substr(json_extract(body,'$.content'),1,240) AS sample FROM entries WHERE bot=? AND " +
        complete +
        " ORDER BY seq DESC LIMIT 50",
    )
    .all(id);
  const files = store.db
    .prepare(
      "SELECT e.id AS message, file.key AS position,file.value AS name,json_extract(e.body,'$.timestampMs') AS time FROM entries e, json_each(e.body,'$.attachmentNames') file WHERE e.bot=? ORDER BY e.seq DESC, file.key LIMIT 100",
    )
    .all(id);
  return { replies, files, name: stem(bot.name + " reply"), formats };
}
function reply(store, id, entryId) {
  store.bot(id);
  const row = store.db
    .prepare(
      "SELECT json_extract(body,'$.content') AS content FROM entries WHERE bot=? AND id=? AND " +
        complete,
    )
    .get(id, entryId);
  if (!row)
    throw Error("Choose a completed model reply from this conversation.");
  return row.content;
}
async function bytes(text, format, print) {
  switch (format) {
    case "md":
    case "txt":
      return Buffer.from(text, "utf8");
    case "docx":
      return documentBytes(text);
    case "xlsx":
      return spreadsheetBytes(text);
    case "pdf":
      return print(text);
    default:
      throw Error("Select a supported file type.");
  }
}
async function save({ parent, dialog, store, files, print }, input) {
  const { id, format, filename, entryId, position } = input;
  if (store.get("selected") !== id)
    throw Error("The selected conversation changed.");
  let data, defaultPath, filters;
  if (Number.isInteger(position)) {
    const entry = store.entry(id, entryId);
    const key = entry?.attachmentPaths?.[position];
    if (!key) throw Error("The attachment is no longer available.");
    const result = files.preview(key, "bytes");
    data = result.bytes;
    defaultPath = result.resolvedName;
  } else {
    if (!Object.hasOwn(formats, format))
      throw Error("Select a supported file type.");
    defaultPath = stem(filename) + "." + format;
    filters = [{ name: formats[format], extensions: [format] }];
    const text = reply(store, id, entryId);
    if (format !== "pdf") data = await bytes(text, format);
  }
  const { filePath, canceled } = await dialog.showSaveDialog(parent, {
    title: filters ? "Save reply" : "Save attachment",
    defaultPath,
    filters,
  });
  if (!filePath || canceled) return false;
  if (filters && path.extname(filePath).toLowerCase() !== "." + format)
    throw Error("Keep the ." + format + " extension when saving.");
  if (store.get("selected") !== id)
    throw Error("The selected conversation changed.");
  if (filters) {
    const text = reply(store, id, entryId);
    if (!data) data = await bytes(text, format, print);
  } else if (!store.entry(id, entryId))
    throw Error("The attachment is no longer available.");
  await fs.promises.writeFile(filePath, data, { mode: 0o600 });
  return true;
}
module.exports = { formats, saveRequest, stem, recent, reply, bytes, save };
