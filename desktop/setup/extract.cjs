"use strict";
// Electron caches handles to opened ASARs until process exit. Read the
// already verified archive in a short-lived process so Windows can remove it.
const { rendererFiles, digest, writeFiles } = require("../renderer.cjs");
const [archive, stage, expected] = process.argv.slice(2);
const files = rendererFiles(archive);
if (digest(files) !== expected) throw Error("Unexpected interface digest.");
writeFiles(stage, files, { cache: true });
process.exit(0);
