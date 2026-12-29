"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const { verifyArchive, reviewed } = require("../prepare.cjs");
const { verifyImage, source } = require("../vendor.cjs");

test("the renderer allowlist requires the reviewed digest for that exact version", () => {
  const latest = reviewed["1.16.0"];
  const previous = reviewed["1.15.1"];
  for (const [version, hash] of Object.entries(reviewed)) {
    assert.match(hash, /^[a-f0-9]{64}$/);
    assert.doesNotThrow(() => verifyArchive(version, hash));
    assert.throws(
      () => verifyArchive(version, hash.slice(0, -1)),
      /Unrecognized/,
    );
  }
  assert.throws(() => verifyArchive("1.16.0", previous), /Unrecognized/);
  assert.throws(() => verifyArchive("1.15.1", latest), /Unrecognized/);
  assert.throws(() => verifyArchive("next", latest), /Unrecognized/);
  assert.throws(() => verifyArchive("constructor", Object), /Unrecognized/);
});

test("the explicit vendor build pins the Apple Silicon image and rejects unexpected sizes before mounting", async () => {
  const url = new URL(source.url);
  assert.equal(url.origin, "https://downloads.cursor.com");
  assert.match(
    url.pathname,
    /stable\/darwin-arm64\/1\.16\.0\/Grok_Bot_1\.16\.0\.dmg$/,
  );
  assert.match(source.digest, /^[a-f0-9]{64}$/);
  await assert.rejects(verifyImage(__filename), /unexpected size/);
});
