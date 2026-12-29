"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { randomUUID } = require("node:crypto");
const { Coordinator } = require("../coordinator.cjs");
const { Store } = require("../store.cjs");
const { Files } = require("../files.cjs");
const { recent, stem, saveRequest, save, reply } = require("../results.cjs");
const { extract } = require("../office/read.cjs");
function fixture(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "openbot-result-"));
  const store = new Store(":memory:");
  const files = new Files(path.join(dir, "files"));
  const events = [];
  const c = new Coordinator(store, {
    attachments: files,
    notify: (event, data) => events.push([event, data]),
    infer: async () => "# Quick result\n\nReady!",
  });
  const id = store.get("selected");
  const ask = (prompt, more = {}) =>
    c.call("sendPrompt", {
      agentId: id,
      clientNonce: randomUUID(),
      prompt,
      ...more,
    });
  t.after(() => {
    c.close();
    store.close();
    fs.rmSync(dir, { recursive: true, force: true });
  });
  return { dir, store, id, files, c, ask, events };
}
test("plain requests suggest a format and keep file names local", () => {
  assert.deepEqual(saveRequest("Save your last reply as a Word document."), {
    format: "docx",
  });
  assert.deepEqual(saveRequest("/save"), { format: "md" });
  assert.deepEqual(saveRequest("/save Friday report.pdf"), {
    format: "pdf",
    filename: "Friday report",
  });
  assert.deepEqual(saveRequest("Export the last answer as Excel"), {
    format: "xlsx",
  });
  assert.equal(saveRequest("Please save some time"), null);
  assert.equal(saveRequest("Write a file named code.js"), null);
  assert.equal(saveRequest("/save script.html"), null);
  assert.equal(stem("NUL"), "Reply");
  assert.equal(stem("../../Documents/path"), "______Documents_path");
});
test("local help and save commands open a review without making model requests", async (t) => {
  const { c, id, events, ask, store } = fixture(t);
  ask("/help");
  ask("/save report.pdf");
  assert.equal(c.active.size, 0);
  assert.equal(recent(store, id).replies.length, 0);
  assert.deepEqual(events.find(([e]) => e === "showResults")?.[1], {
    id,
    format: "pdf",
    filename: "report",
  });
  ask("First real request");
  await c.active.get(id).done;
  assert.equal(recent(store, id).replies.length, 1);
});
test("only completed replies from the chosen chat can be exported", async (t) => {
  const { store, c, id, ask, dir, files } = fixture(t);
  ask("My private message");
  await c.active.get(id).done;
  const [user, model] = store.page({ id }).entries;
  const other = store.create({ name: "Other" });
  for (const key of ["localOnly", "isStreaming", "interrupted"]) {
    const item = { ...model, id: randomUUID(), [key]: true };
    store.saveEntry(id, item);
    assert.throws(() => reply(store, id, item.id));
  }
  assert.deepEqual(
    recent(store, id).replies.map((v) => v.id),
    [model.id],
  );
  assert.throws(() => reply(store, other.id, model.id));
  assert.throws(() => reply(store, id, user.id));
  const filePath = path.join(dir, "Result.docx");
  const dialog = {
    showSaveDialog: async (_, options) => {
      assert.equal(options.defaultPath, "Result.docx");
      return { filePath };
    },
  };
  assert.equal(
    await save(
      { dialog, store, files },
      { id, entryId: model.id, format: "docx", filename: "Result" },
    ),
    true,
  );
  assert.equal(
    await extract(filePath, fs.readFileSync(filePath)),
    "Quick result\n\nReady!",
  );
});
test("a canceled, switched or renamed destination cannot write or print", async (t) => {
  const { dir, store, c, id, ask } = fixture(t);
  ask("Please explain");
  await c.active.get(id).done;
  const data = { id, format: "pdf", entryId: recent(store, id).replies[0].id };
  const print = () => {
    assert.fail("unexpected PDF creation");
  };
  const run = (showSaveDialog) =>
    save({ store, dialog: { showSaveDialog }, print }, data);
  assert.equal(await run(async () => ({ canceled: true })), false);
  await assert.rejects(
    run(async () => ({ filePath: path.join(dir, "wrong.html") })),
    /extension/,
  );
  const filePath = path.join(dir, "wrong.pdf");
  await assert.rejects(
    run(async () => {
      c.select(store.create({ name: "Other" }).id);
      return { filePath };
    }),
    /changed/,
  );
  assert.equal(fs.existsSync(filePath), false);
});
test("Save a copy recovers original attachment bytes, without using the model", async (t) => {
  const { dir, files, c, store, id, ask } = fixture(t);
  const file = files.stage("Minutes.txt", Buffer.from("Agenda"));
  ask("Review", { attachmentPaths: [file.path] });
  await c.active.get(id).done;
  const [item] = recent(store, id).files;
  assert.equal(item.name, "Minutes.txt");
  const filePath = path.join(dir, "Result.txt");
  const dialog = { showSaveDialog: async () => ({ filePath }) };
  await save(
    { dialog, files, store },
    { id, entryId: item.message, position: item.position },
  );
  assert.equal(fs.readFileSync(filePath, "utf8"), "Agenda");
});
