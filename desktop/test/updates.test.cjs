"use strict";
const { test } = require("node:test"),
  assert = require("node:assert/strict");
const fs = require("node:fs"),
  path = require("node:path"),
  os = require("node:os"),
  crypto = require("node:crypto");
const { check, newer, installCommand } = require("../updates.cjs");
const { privateKey, publicKey } = crypto.generateKeyPairSync("ed25519");
const bytes = Buffer.from("fixture installer");
function fixture(t, platform = "win32") {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "open bot test "));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const name =
    "Open-Bot-1.10.0-" +
    (platform === "win32" ? "Windows-x64-Setup.exe" : "macOS-arm64.dmg");
  const sum = crypto.createHash("sha256").update(bytes).digest("hex");
  const manifest = Buffer.from(sum + "  " + name + "\n");
  const responses = new Map([
    [
      "latest",
      JSON.stringify({ tag_name: "v1.10.0", draft: false, prerelease: false }),
    ],
    ["SHA256SUMS.txt", manifest],
    ["SHA256SUMS.txt.sig", crypto.sign(null, manifest, privateKey)],
    [name, bytes],
  ]);
  const args = {
    platform,
    dir,
    current: "1.9.9",
    key: publicKey,
    fetcher: async (url) => new Response(responses.get(url.split("/").pop())),
  };
  return { args, name, responses, sum };
}
test("stable versions compare numerically and reject rollback", () => {
  assert.ok(newer("1.10.0", "1.9.9"));
  for (const v of [
    "1.9.9",
    "1.9.8",
    "1.10.0-beta",
    "1.2",
    "01.10.0",
    "../1.10.0",
  ])
    assert.equal(newer(v, "1.9.9"), false);
});
for (const platform of ["win32", "darwin"])
  test(platform + " stages only the signed platform package", async (t) => {
    const { args, name, sum } = fixture(t, platform);
    const update = await check(args);
    assert.equal(path.basename(update.file), name);
    assert.equal(update.hash, sum);
    assert.deepEqual(fs.readFileSync(update.file), bytes);
    assert.equal(await check({ ...args, current: "2.0.0" }), null);
    const [program, params] = installCommand(
      update,
      platform,
      "/Applications/Open Bot.app",
    );
    assert.ok(program && params.length);
  });
test("untrusted manifests, platform substitution and corrupt downloads never stage", async (t) => {
  for (const item of [
    "SHA256SUMS.txt",
    "SHA256SUMS.txt.sig",
    "package",
    "platform",
  ]) {
    const { args, responses, name } = fixture(t);
    if (item === "platform") args.platform = "darwin";
    else responses.set(item === "package" ? name : item, "tamper");
    await assert.rejects(check(args));
    assert.deepEqual(fs.readdirSync(args.dir), []);
  }
});

test(
  "Windows helper rejects a swapped file and runs the verified installer silently",
  { skip: process.platform !== "win32" },
  (t) => {
    const { spawnSync } = require("node:child_process");
    const { args } = fixture(t);
    const file = path.join(args.dir, "setup fixture.exe");
    const [exe, params, env] = installCommand(
      { file, version: "1.10.0", hash: "0".repeat(64) },
      "win32",
      "",
    );
    env.OB_PID = "2147483647";
    const compile = spawnSync(
      exe,
      [
        "-NoProfile",
        "-NonInteractive",
        "-Command",
        `$ErrorActionPreference='Stop'
 Add-Type -TypeDefinition 'public class Fixture { public static int Main(string[] args){System.IO.File.WriteAllText(System.Environment.GetEnvironmentVariable("OB_FILE")+".ran",string.Join(" ",args));return 0;} }' -OutputAssembly $env:OB_FILE -OutputType ConsoleApplication`,
      ],
      { env, encoding: "utf8", windowsHide: true },
    );
    assert.equal(compile.status, 0, compile.stderr);
    const run = () =>
      spawnSync(exe, params, {
        env,
        encoding: "utf8",
        windowsHide: true,
        timeout: 60000,
      });
    assert.equal(run().status, 1);
    assert.ok(!fs.existsSync(file + ".ran"));
    env.OB_HASH = crypto
      .createHash("sha256")
      .update(fs.readFileSync(file))
      .digest("hex");
    const ok = run();
    assert.equal(ok.status, 0, ok.stderr);
    assert.equal(fs.readFileSync(file + ".ran", "utf8"), "/S");
    assert.ok(!fs.existsSync(file));
  },
);
