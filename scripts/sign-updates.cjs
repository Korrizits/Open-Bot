"use strict";
const fs = require("node:fs"),
  path = require("node:path"),
  crypto = require("node:crypto"),
  os = require("node:os");
const {
  packages,
  allowedNames,
  sha,
} = require("../desktop/verify-release.cjs");
const { keyPem } = require("../desktop/updates.cjs");
const dir = process.argv[2];
if (!dir) throw Error("Pass a freshly staged combined release directory.");
allowedNames(dir);
const sums = path.join(dir, "SHA256SUMS.txt");
const bytes = fs.readFileSync(sums);
const expected = Object.values(packages)
  .sort()
  .map((name) => sha(path.join(dir, name)) + "  " + name + "\n")
  .join("");
if (!bytes.equals(Buffer.from(expected)))
  throw Error("Release checksums differ from staged packages.");
const pem = fs.readFileSync(
  path.join(os.homedir(), ".openbot-release", "updates.pem"),
);
const signature = crypto.sign(null, bytes, pem);
if (!crypto.verify(null, bytes, keyPem, signature))
  throw Error("Unexpected release key.");
fs.writeFileSync(sums + ".sig", signature, { flag: "wx" });
console.log("Signed and verified all three package checksums.");
