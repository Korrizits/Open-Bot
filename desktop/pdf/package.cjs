"use strict";
const fs = require("node:fs"),
  path = require("node:path");
function stageReader(resources) {
  const reader = path.join(resources, "Reader");
  const pkg = path.join(__dirname, "../node_modules/pdfjs-dist");
  fs.mkdirSync(path.join(reader, "cmaps"), { recursive: true });
  for (const name of ["preload.cjs", "index.html", "read.mjs"])
    fs.copyFileSync(path.join(__dirname, name), path.join(reader, name));
  for (const name of ["pdf.min.mjs", "pdf.worker.min.mjs"])
    fs.copyFileSync(path.join(pkg, "build", name), path.join(reader, name));
  for (const file of fs.readdirSync(path.join(pkg, "cmaps"))) {
    if (!/^(?:LICENSE|[a-zA-Z0-9_.-]+\.bcmap)$/.test(file)) continue;
    fs.copyFileSync(
      path.join(pkg, "cmaps", file),
      path.join(reader, "cmaps", file),
    );
  }
  fs.copyFileSync(
    path.join(pkg, "LICENSE"),
    path.join(reader, "PDF.js-LICENSE"),
  );
}
module.exports = { stageReader };
