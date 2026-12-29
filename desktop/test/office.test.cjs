"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { ZipFile } = require("yazl");
const {
  documentBytes,
  spreadsheetBytes,
  table,
} = require("../office/write.cjs");
const { extract } = require("../office/read.cjs");
const { Files } = require("../files.cjs");
const { Store } = require("../store.cjs");
const { Coordinator } = require("../coordinator.cjs");
async function archive(source) {
  const zip = new ZipFile();
  const chunks = [];
  zip.outputStream.on("data", (chunk) => chunks.push(chunk));
  const done = new Promise((resolve, reject) => {
    zip.on("error", reject);
    zip.outputStream.once("end", resolve);
  });
  for (const [file, text] of Object.entries(source))
    zip.addBuffer(Buffer.from(text), file);
  zip.end();
  await done;
  return Buffer.concat(chunks);
}
test("formatted Word exports round trip Unicode, punctuation and literal markup", async () => {
  const output = await documentBytes("# Test\n\n**Payment** < 5 & #2 → 東京.");
  assert.equal(
    await extract("file.docx", output),
    "Test\n\nPayment < 5 & #2 → 東京.",
  );
});
test("Word text ignores comments, revisions marked deleted and embedded files", async () => {
  const bytes = await archive({
    "word/document.xml":
      "<w:document><w:p><w:r><w:t>Hello &amp; welcome</w:t></w:r><w:del><w:t>removed</w:t></w:del></w:p></w:document>",
    "word/comments.xml": "Hidden notes",
    "word/embeddings/file": "Extra",
  });
  assert.equal(await extract("file.DOCX", bytes), "Hello & welcome");
});
test("Office import rejects DTDs, oversized text, damaged archives and incorrect extensions", async () => {
  for (const xml of [
    "<!DOCTYPE document><document><t>Test</t></document>",
    "<document><t>" + "X".repeat(300001) + "</t></document>",
    "<document><t>unclosed",
  ]) {
    await assert.rejects(
      extract("file.docx", await archive({ "word/document.xml": xml })),
    );
  }
  await assert.rejects(extract("example.docx", Buffer.from("not a zip")));
  await assert.rejects(extract("example.xlsx", await documentBytes("hello")));
  await assert.rejects(extract("example.docm", await documentBytes("hello")));
});
test("PowerPoint slides are read in numeric order without notes and hidden slides", async () => {
  const slide = (n, hidden = false) =>
    "<p:sld" +
    (hidden ? ' show="0"' : "") +
    "><a:p><a:t>Slide " +
    n +
    "</a:t></a:p></p:sld>";
  const bytes = await archive({
    "ppt/slides/slide10.xml": slide(10),
    "ppt/slides/slide1.xml": slide(1),
    "ppt/notesSlides/notesSlide1.xml": slide(99),
    "ppt/slides/slide3.xml": slide(3, true),
    "ppt/slides/slide2.xml": slide(2),
  });
  assert.equal(
    await extract("file.pptx", bytes),
    "Slide 1\n\nSlide 2\n\nSlide 10",
  );
});
test("Excel output treats formula-like strings as text and respects escaped pipes", async () => {
  const value = "Response\n| A | B |\n|:---|---:|\n| =2+2 | X\\|Y |\n\nDone.";
  assert.deepEqual(table(value), [
    ["A", "B"],
    ["=2+2", "X|Y"],
  ]);
  const bytes = await spreadsheetBytes(value);
  assert.equal(
    await extract("report.xlsx", bytes),
    "[Results]\nA1 = A\nB1 = B\nA2 = =2+2\nB2 = X|Y",
  );
  assert.throws(() => spreadsheetBytes("One column"));
});
test("XLSX sheets respect visible ranges and only report referenced cached values", async () => {
  const bytes = await archive({
    "xl/workbook.xml":
      '<workbook><sheet name="Notes" r:id="r1"/><sheet name="Hidden" r:id="r2" state="hidden"/></workbook>',
    "xl/_rels/workbook.xml.rels":
      '<Relationships><Relationship Id="r1" Target="/xl/worksheets/sheet1.xml"/><Relationship Id="r2" Target="worksheets/sheet2.xml"/></Relationships>',
    "xl/sharedStrings.xml":
      "<sst><si><t>Example</t></si><si><t>Not used</t></si></sst>",
    "xl/worksheets/sheet1.xml":
      '<sheet><col min="2" max="2" hidden="1"/><row><c r="A1" t="s"><v>0</v></c><c r="B1"><v>hidden column</v></c><c r="C1"><f>2+3</f><v>5</v></c></row><row hidden="true"><c r="A2"><v>hidden row</v></c></row></sheet>',
    "xl/worksheets/sheet2.xml":
      '<sheet><row><c r="A1"><v>Hidden sheet</v></c></row></sheet>',
  });
  assert.equal(
    await extract("report.xlsx", bytes),
    "[Notes]\nA1 = Example\nC1 = 5",
  );
});
test("attachment previews, twenty-card replies and discard handle Office files without sending archives", async (t) => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "openbot-office-"));
  const f = new Files(dir);
  const store = new Store(":memory:");
  const c = new Coordinator(store, { attachments: f });
  t.after(() => {
    c.close();
    store.close();
    fs.rmSync(dir, { recursive: true, force: true });
  });
  const content = await documentBytes("Review document");
  const preview = await f.stage("Document.docx", content);
  assert.ok(preview.ok);
  assert.deepEqual(f.preview(preview.path, "bytes").bytes, content);
  assert.equal(f.preview(preview.path, "text").text, "Review document");
  assert.equal((await f.stage("Bad.docx", Buffer.from("text"))).ok, false);
  assert.equal(
    (await f.stage("Fake.docx", Buffer.from("504b0304", "hex"))).ok,
    false,
  );
  const keys = Array.from(
    { length: 19 },
    (_, n) => f.stage(n + ".txt", Buffer.from("hello")).path,
  ).concat(preview.path);
  const files = f.prepare(keys, "Read");
  assert.match(files.context, /Document\.docx\nReview document/);
  assert.throws(() => f.prepare([...keys, keys[0]], "Read"), /twenty/);
  const id = store.get("main");
  const msg = {
    kind: "message",
    id: require("node:crypto").randomUUID(),
    role: "user",
    content: "",
    timestampMs: Date.now(),
    ...files,
  };
  store.saveEntry(id, msg);
  assert.equal(c.target(id, msg.id + "-19").file, 19);
  assert.throws(() => c.target(id, msg.id + "-20"));
  c.call("deleteAgents", { ids: [id] });
  assert.equal(fs.readdirSync(f.documents).length, 0);
});
