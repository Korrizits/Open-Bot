"use strict";
const { app, BrowserWindow } = require("electron");
const { stageReader } = require("../pdf/package.cjs");
const { reader } = require("../pdf/main.cjs");
const fs = require("node:fs"),
  path = require("node:path"),
  os = require("node:os"),
  assert = require("node:assert/strict");
const temp = fs.mkdtempSync(path.join(os.tmpdir(), "bot-pdf-"));
app.setPath("userData", temp);
app
  .whenReady()
  .then(async () => {
    const win = new BrowserWindow({
      show: false,
      webPreferences: { sandbox: true, nodeIntegration: false },
    });
    try {
      await win.loadURL("data:text/html,Local%20PDF%20test%20A4");
      const bytes = await win.webContents.printToPDF({});
      stageReader(temp);
      const read = reader(temp);
      const extracted = await read(bytes);
      assert.match(
        extracted.text || "",
        /Local PDF test A4/,
        extracted.problem,
      );
      assert.ok((await read(Buffer.from("%PDF-broken"))).problem);
      console.log(
        "✓ Sandboxed desktop reader accepted a searchable PDF and rejected broken input",
      );
    } finally {
      win.destroy();
    }
  })
  .catch((error) => {
    console.error(error);
    process.exitCode = 1;
  })
  .finally(() => {
    app.exit(process.exitCode || 0);
  });
app.on("quit", () => {
  try {
    fs.rmSync(temp, { recursive: true, force: true });
  } catch {}
});
