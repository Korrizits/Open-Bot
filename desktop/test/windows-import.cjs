"use strict";
const { app } = require("electron");
const path = require("node:path");
const fs = require("original-fs");
const assert = require("node:assert/strict");
const { prepareCache } = require("../setup/import.cjs");
const [root, archive, renderer] = process.argv.slice(2);
app.setPath("userData", root);
app
  .whenReady()
  .then(async () => {
    const prepare = (hash) =>
      prepareCache({
        source: path.join(root, "sample.asar"),
        cache: path.join(root, "interface"),
        target: { payload: true, archive, renderer: hash },
        signal: AbortSignal.timeout(30000),
      });
    assert.equal((await prepare(renderer)).toString(), "bridge");
    await assert.rejects(prepare("0".repeat(64)), /integrity/);
    assert.equal(
      fs.readFileSync(path.join(root, "interface/source.cjs"), "utf8"),
      "bridge",
    );
    assert.ok(
      !fs.readdirSync(root).some((name) => name.startsWith("prepare-")),
    );
    app.exit(0);
  })
  .catch((error) => {
    console.error(error);
    app.exit(1);
  });
