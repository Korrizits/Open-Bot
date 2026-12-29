"use strict";
const { ZipFile } = require("yazl");
const xmlns = "http://schemas.openxmlformats.org/";
const rel = xmlns + "officeDocument/2006/relationships";
const word = xmlns + "wordprocessingml/2006/main";
const sheet = xmlns + "spreadsheetml/2006/main";
const escape = (text) =>
  text
    .toWellFormed()
    .replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\ufffe\uffff]/g, "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
function relationships(type, target) {
  return (
    '<Relationships xmlns="' +
    xmlns +
    'package/2006/relationships"><Relationship Id="rId1" Type="' +
    rel +
    "/" +
    type +
    '" Target="' +
    target +
    '"/></Relationships>'
  );
}
function archive(main, parts, types) {
  const zip = new ZipFile();
  const result = new Promise((resolve, reject) => {
    const buffers = [];
    zip.on("error", reject);
    zip.outputStream.on("error", reject);
    zip.outputStream.on("data", (chunk) => buffers.push(chunk));
    zip.outputStream.on("end", () => resolve(Buffer.concat(buffers)));
  });
  parts["_rels/.rels"] = relationships("officeDocument", main);
  parts["[Content_Types].xml"] =
    '<Types xmlns="' +
    xmlns +
    'package/2006/content-types">' +
    '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>' +
    Object.entries(types)
      .map(
        ([part, type]) =>
          '<Override PartName="/' +
          part +
          '" ContentType="application/vnd.openxmlformats-officedocument.' +
          type +
          '+xml"/>',
      )
      .join("") +
    "</Types>";
  for (const [key, value] of Object.entries(parts))
    zip.addBuffer(
      Buffer.from(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' + value,
      ),
      key,
    );
  zip.end();
  return result;
}
function documentBytes(text) {
  if (!text.trim() || text.length > 250000)
    throw Error("Choose a shorter reply.");
  const paragraphs = text.split(/\r?\n/).map((line) => {
    const title = line.match(/^(#{1,4})\s+(.+)/);
    const value = title ? title[2] : line;
    const size = title ? [36, 32, 28, 24][title[1].length - 1] : 22;
    const runs = value.split(/(\*\*[^*]+\*\*)/g).map((v, i) => {
      const strong = i % 2;
      return (
        "<w:r><w:rPr>" +
        (strong || title ? "<w:b/>" : "") +
        '<w:sz w:val="' +
        size +
        '"/></w:rPr><w:t xml:space="preserve">' +
        escape(strong ? v.slice(2, -2) : v) +
        "</w:t></w:r>"
      );
    });
    return (
      '<w:p><w:pPr><w:spacing w:after="120" w:line="300" w:lineRule="auto"/></w:pPr>' +
      runs.join("") +
      "</w:p>"
    );
  });
  return archive(
    "word/document.xml",
    {
      "word/document.xml":
        '<w:document xmlns:w="' +
        word +
        '"><w:body>' +
        paragraphs.join("") +
        '<w:sectPr><w:pgSz w:w="12240" w:h="15840"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440"/></w:sectPr></w:body></w:document>',
    },
    { "word/document.xml": "wordprocessingml.document.main" },
  );
}
function table(text) {
  const lines = text.split(/\r?\n/);
  const cells = (row) =>
    row
      .trim()
      .replace(/^\||(?<!\\)\|$/g, "")
      .split(/(?<!\\)\|/)
      .map((c) => c.trim().replaceAll("\\|", "|"));
  for (let i = 1; i < lines.length; i++) {
    if (!lines[i].includes("|")) continue;
    const ruler = cells(lines[i]);
    if (
      ruler.length < 2 ||
      ruler.length > 26 ||
      !ruler.every((s) => /^:?-{2,}:?$/.test(s))
    )
      continue;
    const rows = [cells(lines[i - 1])];
    if (rows[0].length !== ruler.length) continue;
    for (let j = i + 1; j < lines.length && lines[j].includes("|"); j++) {
      const row = cells(lines[j]);
      if (row.length !== ruler.length)
        throw Error("Choose a table with the same number of columns per row.");
      rows.push(row);
    }
    if (rows.length > 1) return rows;
  }
  throw Error("Choose a reply with a Markdown table of two to 26 columns.");
}
function spreadsheetBytes(text) {
  const rows = table(text);
  if (
    rows.length > 5000 ||
    rows.some((row) => row.some((cell) => cell.length > 32767))
  )
    throw Error("Choose a smaller table.");
  // All cells use inline strings, including values that look like formulas.
  const data = rows.map((row, index) => {
    const cells = row.map(
      (value, i) =>
        '<c r="' +
        String.fromCharCode(65 + i) +
        (index + 1) +
        '" t="inlineStr"><is><t xml:space="preserve">' +
        escape(value) +
        "</t></is></c>",
    );
    return '<row r="' + (index + 1) + '">' + cells.join("") + "</row>";
  });
  const cols = rows[0].map(
    (_, i) =>
      '<col min="' +
      (i + 1) +
      '" max="' +
      (i + 1) +
      '" width="' +
      Math.min(55, Math.max(14, ...rows.map((r) => r[i].length + 3))) +
      '" customWidth="1"/>',
  );
  return archive(
    "xl/workbook.xml",
    {
      "xl/workbook.xml":
        '<workbook xmlns="' +
        sheet +
        '" xmlns:r="' +
        rel +
        '"><sheets><sheet name="Results" sheetId="1" r:id="rId1"/></sheets></workbook>',
      "xl/_rels/workbook.xml.rels": relationships(
        "worksheet",
        "worksheets/sheet1.xml",
      ),
      "xl/worksheets/sheet1.xml":
        '<worksheet xmlns="' +
        sheet +
        '"><cols>' +
        cols.join("") +
        "</cols><sheetData>" +
        data.join("") +
        "</sheetData></worksheet>",
    },
    {
      "xl/workbook.xml": "spreadsheetml.sheet.main",
      "xl/worksheets/sheet1.xml": "spreadsheetml.worksheet",
    },
  );
}
module.exports = { documentBytes, spreadsheetBytes, table };
