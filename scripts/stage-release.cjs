"use strict";
// Assemble packages after native verification on their respective hosts.
const fs = require("node:fs");
const path = require("node:path");
const {
  packages,
  sha,
  allowedNames,
} = require("../desktop/verify-release.cjs");

function stage(inputs, output) {
  if (fs.existsSync(output)) throw Error("Choose a new release directory.");
  const tmp = fs.mkdtempSync(path.join(path.dirname(output), ".release-"));
  try {
    const lines = [];
    for (const [platform, name] of Object.entries(packages)) {
      const source = path.join(inputs[platform], name);
      const receipt = path.join(
        inputs[platform],
        platform === "phone" ? "SHA256SUMS.txt" : name + ".sha256",
      );
      const expected = sha(source) + "  " + name;
      if (fs.readFileSync(receipt, "utf8").trimEnd() !== expected)
        throw Error("Build checksum mismatch for " + name);
      const copy = path.join(tmp, name);
      fs.copyFileSync(source, copy, fs.constants.COPYFILE_EXCL);
      if (sha(copy) + "  " + name !== expected)
        throw Error("Staged checksum mismatch for " + name);
      lines.push({ name, expected });
    }
    lines.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
    fs.writeFileSync(
      path.join(tmp, "SHA256SUMS.txt"),
      lines.map((line) => line.expected + "\n").join(""),
      { flag: "wx" },
    );
    allowedNames(tmp);
    fs.renameSync(tmp, output);
  } catch (error) {
    fs.rmSync(tmp, { recursive: true, force: true });
    throw error;
  }
}

if (require.main === module) {
  if (process.argv.length !== 6)
    throw Error(
      "Usage: node scripts/stage-release.cjs WINDOWS_DIR MAC_DIR IPHONE_DIR NEW_DIR",
    );
  const [windows, mac, phone, output] = process.argv.slice(2);
  stage({ windows, mac, phone }, output);
}
module.exports = { stage };
