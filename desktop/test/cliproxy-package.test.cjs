"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const { stageProxy, verifyProxy, targets } = require("../cliproxy-package.cjs");

function temp(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "openbot proxy "));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  return dir;
}

test("only reviewed desktop platforms can bundle the sign-in helper", (t) => {
  assert.throws(() => stageProxy(temp(t), "linux"), /Unsupported/);
  assert.deepEqual(Object.keys(targets).sort(), ["darwin", "win32"]);
});

for (const platform of ["darwin", "win32"]) {
  test(
    platform + " rejects a corrupted cached proxy before extraction",
    (t) => {
      const dir = temp(t);
      fs.writeFileSync(path.join(dir, targets[platform].name), "broken");
      assert.throws(() => stageProxy(dir, platform, dir), /verification/);
      assert.equal(fs.existsSync(path.join(dir, "cliproxy")), false);
    },
  );

  test(platform + " checks the packaged helper inventory", (t) => {
    const dir = temp(t);
    const folder = path.join(dir, "cliproxy");
    fs.mkdirSync(folder);
    fs.writeFileSync(path.join(folder, "LICENSE"), "bad");
    assert.throws(() => verifyProxy(dir, platform), /inventory/);
    fs.writeFileSync(path.join(folder, targets[platform].binary), "bad");
    assert.throws(() => verifyProxy(dir, platform), /verification/);
    fs.writeFileSync(path.join(folder, "config.yaml"), "unexpected");
    assert.throws(() => verifyProxy(dir, platform), /inventory/);
  });
}
