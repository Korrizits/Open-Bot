"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { packages, sha } = require("../desktop/verify-release.cjs");
const { stage } = require("../scripts/stage-release.cjs");

function fixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "release-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const output = path.join(root, "combined");
  const inputs = {};
  for (const [platform, name] of Object.entries(packages)) {
    const folder = path.join(root, platform);
    fs.mkdirSync(folder);
    inputs[platform] = folder;
    const file = path.join(folder, name);
    fs.writeFileSync(file, platform);
    const receipt = platform === "phone" ? "SHA256SUMS.txt" : name + ".sha256";
    fs.writeFileSync(
      path.join(folder, receipt),
      sha(file) + "  " + name + "\r\n",
    );
  }
  return { inputs, output };
}

test("stage only this version's three verified builds and one portable manifest", (t) => {
  const { inputs, output } = fixture(t);
  fs.writeFileSync(path.join(inputs.windows, "private.txt"), "unrelated");
  stage(inputs, output);
  const names = Object.values(packages).sort();
  assert.deepEqual(
    fs.readdirSync(output).sort(),
    [...names, "SHA256SUMS.txt"].sort(),
  );
  assert.equal(
    fs.readFileSync(path.join(output, "SHA256SUMS.txt"), "utf8"),
    names
      .map((name) => sha(path.join(output, name)) + "  " + name + "\n")
      .join(""),
  );
  assert.throws(() => stage(inputs, output));
});

for (const problem of ["missing", "modified", "wrong receipt"]) {
  test("no partial release when an iPhone build is " + problem, (t) => {
    const { inputs, output } = fixture(t);
    const phone = path.join(inputs.phone, packages.phone);
    if (problem === "missing") fs.unlinkSync(phone);
    if (problem === "modified") fs.appendFileSync(phone, "changed");
    if (problem === "wrong receipt")
      fs.writeFileSync(
        path.join(inputs.phone, "SHA256SUMS.txt"),
        sha(phone) + "  wrong.ipa\n",
      );
    assert.throws(() => stage(inputs, output));
    assert.equal(fs.existsSync(output), false);
  });
}
