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

const {
  mac,
  windows,
  versionFromLocation,
  checkRelease,
  targetFor,
} = require("../compatibility.cjs");
const { digest, writeFiles, verifiedCache } = require("../renderer.cjs");
const fs = require("node:fs"),
  path = require("node:path"),
  os = require("node:os");
test("version checks read official redirect metadata without following it or trusting other hosts", async () => {
  for (const target of [mac, windows]) {
    assert.equal(targetFor(...target.platform.split("-")), target);
    assert.equal(versionFromLocation(target, target.url), target.version);
    const url = target.url.replaceAll("1.16.0", "2.0.1");
    assert.equal(
      await checkRelease(target, async (channel, options) => {
        assert.equal(channel, target.channel);
        assert.equal(options.redirect, "manual");
        assert.equal(options.method, "HEAD");
        assert.equal(options.credentials, "omit");
        return Response.redirect(url, 307);
      }),
      "2.0.1",
    );
    for (const bad of [
      url.replace("https:", "http:"),
      url + "?other",
      url + "#fragment",
      url.replace("downloads.", "user@downloads."),
      url.replace("cursor.com", "cursor.com.example"),
      url.replace("2.0.1", "1.16.0"),
      url.replace("2.0.1", "next"),
    ])
      assert.throws(() => versionFromLocation(target, bad));
    await assert.rejects(
      checkRelease(target, async () => new Response("not a redirect")),
    );
  }
  assert.throws(() => targetFor("linux", "x64"));
});
test("a local cache must still match all trusted files and cannot introduce new scripts", (t) => {
  const d = fs.mkdtempSync(path.join(os.tmpdir(), "bot-interface-"));
  t.after(() => fs.rmSync(d, { recursive: true, force: true }));
  const files = new Map([
    ["assets/ui.js", Buffer.from("sample")],
    ["index.html", Buffer.from("home")],
    ["source.cjs", Buffer.from("bridge")],
  ]);
  const target = { renderer: digest(files) };
  writeFiles(d, files, { cache: true });
  assert.equal(verifiedCache(d, target).toString(), "bridge");
  fs.writeFileSync(path.join(d, "assets", "untrusted.js"), "");
  assert.throws(() => verifiedCache(d, target));
  fs.unlinkSync(path.join(d, "assets", "untrusted.js"));
  fs.writeFileSync(path.join(d, "source.cjs"), "different");
  assert.throws(() => verifiedCache(d, target));
  fs.writeFileSync(path.join(d, "source.cjs"), "bridge");
  fs.writeFileSync(path.join(d, "extra.txt"), "new");
  assert.throws(() => verifiedCache(d, target));
});
test("first-run downloads verify the byte count and digest without modifying a previous workspace", async (t) => {
  const { receive } = require("../setup/import.cjs");
  const { Readable } = require("node:stream");
  const { createHash } = require("node:crypto");
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "bot-test-receive-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const file = (name) => path.join(root, name);
  const bytes = Buffer.from("unit test");
  const packet = {
    size: bytes.length,
    digest: createHash("sha256").update(bytes).digest("hex"),
  };
  const ok = new AbortController();
  await receive(Readable.from([bytes]), file("ok"), packet, ok.signal);
  assert.deepEqual(fs.readFileSync(file("ok")), bytes);
  await assert.rejects(
    receive(Readable.from([bytes]), file("ok"), packet, ok.signal),
  );
  await assert.rejects(
    receive(
      Readable.from([bytes]),
      file("short"),
      { ...packet, size: bytes.length + 1 },
      ok.signal,
    ),
  );
  await assert.rejects(
    receive(
      Readable.from([bytes]),
      file("big"),
      { ...packet, size: 2 },
      ok.signal,
    ),
  );
  await assert.rejects(
    receive(
      Readable.from([bytes]),
      file("wrong"),
      { ...packet, digest: "invalid" },
      ok.signal,
    ),
  );
  await assert.rejects(
    receive(
      Readable.from([bytes]),
      file("canceled"),
      packet,
      AbortSignal.abort(),
    ),
  );
});
test("desktop archive contains only reviewed app, setup and document reader files", async (t) => {
  const { packageApp, verifyPackage } = require("../package-app.cjs");
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "bot-package-"));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  await packageApp(path.join(dir, "source"), dir, true);
  const archive = path.join(dir, "app.asar");
  verifyPackage(archive, true);
  assert.throws(() => verifyPackage(archive, false));
  const entries = require("@electron/asar")
    .listPackage(archive)
    .map((name) => name.replaceAll("\\", "/"));
  assert.ok(entries.includes("/node_modules/buffer-crc32/dist/index.cjs"));
  assert.ok(entries.includes("/node_modules/xmlchars/xml/1.0/ed5.js"));
  assert.ok(
    !entries.some((v) =>
      /grok[- ]bot|interface\.json|channels\.json|workspace\.sqlite|app\.asar|\.dmg|\.exe/i.test(
        v,
      ),
    ),
  );
});
