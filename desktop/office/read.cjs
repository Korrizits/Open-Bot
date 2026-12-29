"use strict";
const { fromBufferPromise } = require("yauzl");
const { SaxesParser } = require("saxes");
const { crc32 } = require("node:zlib");

// Read a bounded set of XML parts in memory. No extraction to paths, no DTDs,
// scripts, external relationships, links, comments, speaker notes or formulas.
const types = {
  docx: /^word\/document\.xml$/,
  pptx: /^ppt\/slides\/slide[1-9]\d{0,3}\.xml$/,
  xlsx: /^xl\/(?:workbook\.xml|_rels\/workbook\.xml\.rels|sharedStrings\.xml|worksheets\/sheet[1-9]\d{0,3}\.xml)$/,
};
const maxText = 300000;
const invalid = () => {
  throw Error("Choose a smaller, readable Office document without encryption.");
};
function kind(name) {
  return /\.(docx|xlsx|pptx)$/i.exec(name)?.[1].toLowerCase();
}
async function parts(bytes, format) {
  if (!types[format] || bytes.length > 8 * 1024 * 1024) invalid();
  const zip = await fromBufferPromise(bytes, {
    lazyEntries: true,
    strictFileNames: true,
  });
  const items = new Map();
  try {
    if (zip.entryCount > 3000) invalid();
    let remain = 12 * 1024 * 1024;
    for await (const entry of zip.eachEntry()) {
      const key = entry.fileName;
      if (!types[format].test(key)) continue;
      if (
        entry.isEncrypted() ||
        items.has(key) ||
        items.size >= 240 ||
        entry.uncompressedSize > Math.min(6 * 1024 * 1024, remain)
      )
        invalid();
      const stream = await zip.openReadStreamPromise(entry);
      const data = [];
      let size = 0;
      for await (const chunk of stream) {
        size += chunk.length;
        remain -= chunk.length;
        if (size > entry.uncompressedSize || remain < 0) invalid();
        data.push(chunk);
      }
      const raw = Buffer.concat(data);
      if (size !== entry.uncompressedSize || crc32(raw) !== entry.crc32)
        invalid();
      items.set(key, new TextDecoder("utf-8", { fatal: true }).decode(raw));
    }
  } finally {
    zip.close();
  }
  return items;
}
const tag = (node) => node.name.split(":").at(-1);
function xml(body, { open, close, text }) {
  if (!body) invalid();
  let depth = 0,
    count = 0;
  const parser = new SaxesParser();
  parser.on("doctype", invalid);
  parser.on("opentag", (node) => {
    if (++depth > 100 || ++count > 150000) invalid();
    open?.(tag(node), node.attributes, depth);
  });
  parser.on("closetag", (node) => {
    close?.(tag(node), depth);
    depth--;
  });
  if (text) {
    parser.on("text", text);
    parser.on("cdata", text);
  }
  parser.write(body).close();
}
function prose(body, format) {
  const out = [];
  let hidden = 0,
    inText = false;
  xml(body, {
    open(name, attrs, depth) {
      if (hidden) return;
      if (depth === 1) {
        if (name !== (format === "docx" ? "document" : "sld")) invalid();
        if (attrs.show === "0" || attrs.show === "false") hidden = depth;
      }
      if (["del", "moveFrom", "instrText", "delText", "extLst"].includes(name))
        hidden = depth;
      if (name === "t") inText = true;
      if (name === "br" || name === "cr") out.push("\n");
      if (name === "tab") out.push("\t");
    },
    close(name, depth) {
      if (hidden) {
        if (hidden === depth) hidden = 0;
        return;
      }
      if (name === "t") inText = false;
      if (name === "p") out.push("\n");
    },
    text(value) {
      if (inText && !hidden) out.push(value);
    },
  });
  return out.join("").trim();
}
function workbook(items) {
  const relationships = new Map(),
    sheets = [],
    strings = [];
  xml(items.get("xl/_rels/workbook.xml.rels"), {
    open(name, a) {
      if (name !== "Relationship" || a.TargetMode === "External") return;
      const path = /^(?:\/xl\/)?(worksheets\/sheet[1-9]\d{0,3}\.xml)$/.exec(
        a.Target,
      );
      if (path) relationships.set(a.Id, "xl/" + path[1]);
    },
  });
  xml(items.get("xl/workbook.xml"), {
    open(name, a) {
      if (name !== "sheet" || (a.state && a.state !== "visible")) return;
      const key = relationships.get(a["r:id"]);
      if (key && items.has(key)) sheets.push({ key, name: a.name });
    },
  });
  if (items.has("xl/sharedStrings.xml")) {
    let value = null,
      inText = false;
    xml(items.get("xl/sharedStrings.xml"), {
      open(name) {
        if (name === "si") value = "";
        if (name === "t") inText = true;
      },
      close(name) {
        if (name === "t") inText = false;
        if (name === "si") {
          strings.push(value);
          value = null;
        }
      },
      text(s) {
        if (inText && value !== null) value += s;
      },
    });
  }
  const out = [];
  let length = 0;
  const add = (value) => {
    length += value.length;
    if (length > maxText) invalid();
    out.push(value);
  };
  for (const sheet of sheets) {
    let hidden = false,
      cell = null,
      inValue = false;
    const columns = [];
    let header = false;
    xml(items.get(sheet.key), {
      open(name, a) {
        if (name === "col" && /^(1|true)$/.test(a.hidden)) {
          if (columns.length > 128) invalid();
          columns.push([Number(a.min), Number(a.max)]);
        }
        if (name === "row") hidden = /^(1|true)$/.test(a.hidden);
        if (name === "c" && !hidden) {
          const ref = /^([A-Z]{1,3})[1-9]\d{0,6}$/.exec(a.r);
          let column = 0;
          if (ref)
            for (const ch of ref[1])
              column = column * 26 + ch.charCodeAt(0) - 64;
          if (
            !columns.some(([first, last]) => column >= first && column <= last)
          )
            cell = { ref: ref?.[0], type: a.t, raw: "" };
        }
        if (name === "v" || (name === "t" && cell?.type === "inlineStr"))
          inValue = true;
      },
      close(name) {
        if (name === "t" || name === "v") inValue = false;
        if (name === "c" && cell) {
          const { raw, type, ref } = cell;
          const value =
            type === "s"
              ? /^\d+$/.test(raw)
                ? strings[Number(raw)]
                : null
              : raw;
          if (value) {
            if (!header) {
              add("[" + sheet.name + "]\n");
              header = true;
            }
            add((ref ? ref + " = " : "") + value + "\n");
          }
          cell = null;
        }
      },
      text(s) {
        if (cell && inValue) cell.raw += s;
      },
    });
  }
  return out.join("").trim();
}
async function extract(name, bytes) {
  const format = kind(name);
  const files = await parts(bytes, format);
  let text;
  if (format === "xlsx") text = workbook(files);
  else if (format === "docx")
    text = prose(files.get("word/document.xml"), format);
  else
    text = Array.from(files.keys())
      .sort((a, b) => a.localeCompare(b, "en", { numeric: true }))
      .map((k) => prose(files.get(k), format))
      .filter(Boolean)
      .join("\n\n");
  if (!text || Buffer.byteLength(text) > maxText) invalid();
  return text;
}
module.exports = { kind, extract };
