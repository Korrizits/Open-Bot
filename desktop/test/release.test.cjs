"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const {
  sha,
  inventory,
  allowedNames,
  verifyTree,
  packages,
} = require("../verify-release.cjs");
function setup(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "openbot-dist-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  return root;
}
test("release folder rejects private assets and permits only the three named packages and digests", (t) => {
  const dir = setup(t);
  for (const name of [...Object.values(packages), "SHA256SUMS.txt"])
    fs.writeFileSync(path.join(dir, name), "sample");
  allowedNames(dir);
  fs.writeFileSync(path.join(dir, "accidental.txt"), "private");
  assert.throws(() => allowedNames(dir), /Unexpected release entry/);
  fs.unlinkSync(path.join(dir, "accidental.txt"));
  fs.mkdirSync(path.join(dir, "Resources"));
  assert.throws(() => allowedNames(dir), /Unexpected release entry/);
});
test("installer inventories compare nested payloads byte for byte", (t) => {
  const dir = setup(t);
  fs.mkdirSync(path.join(dir, "resources"));
  const file = path.join(dir, "resources", "notice.md");
  fs.writeFileSync(file, "abc");
  const expected = inventory(dir);
  assert.deepEqual(Object.keys(expected), ["resources/notice.md"]);
  assert.equal(
    sha(file),
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  );
  const extra = path.join(dir, "uninstall.txt");
  fs.writeFileSync(extra, "test");
  assert.throws(
    () => verifyTree(inventory(dir), expected),
    /Unexpected package member/,
  );
  verifyTree(inventory(dir), expected, (name) => name === "uninstall.txt");
  fs.unlinkSync(extra);
  fs.writeFileSync(file, "def");
  assert.throws(() => verifyTree(inventory(dir), expected), /modified/);
  fs.unlinkSync(file);
  assert.throws(() => verifyTree(inventory(dir), expected), /Missing/);
});

test("desktop-only verification selects the host package and rejects other targets", () => {
  const { desktopTarget } = require("../verify-release.cjs");
  assert.equal(desktopTarget("win32", "x64"), "windows");
  assert.equal(desktopTarget("darwin", "arm64"), "mac");
  assert.throws(() => desktopTarget("darwin", "x64"), /unsupported/i);
  assert.throws(() => desktopTarget("linux", "x64"), /unsupported/i);
});
