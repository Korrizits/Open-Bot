"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { createHash, randomUUID } = require("node:crypto");
const { execFileSync } = require("node:child_process");
const { verifyPackage } = require("./package-app.cjs");
const { version } = require("./package.json");
const root = path.join(__dirname, "..");
const build = path.join(root, "build");
const release = path.join(build, "release");
const prefix = "Open-Bot-" + version + "-";
const packages = {
  mac: prefix + "macOS-arm64.dmg",
  windows: prefix + "Windows-x64-Setup.exe",
  phone: prefix + "iPhone-unsigned.ipa",
};
const sums = "SHA256SUMS.txt";
function check(ok, description) {
  if (!ok) throw Error(description);
}
function run(cmd, args, extra = {}) {
  return execFileSync(cmd, args, {
    encoding: "utf8",
    maxBuffer: 4 * 1024 * 1024,
    timeout: 300000,
    ...extra,
  });
}
function sha(file) {
  check(
    fs.lstatSync(file).isFile(),
    "Expected a regular file: " + path.basename(file),
  );
  const fd = fs.openSync(file, "r");
  const chunk = Buffer.allocUnsafe(1024 * 1024);
  try {
    const hash = createHash("sha256");
    let n;
    while ((n = fs.readSync(fd, chunk, 0, chunk.length, null)))
      hash.update(chunk.subarray(0, n));
    return hash.digest("hex");
  } finally {
    fs.closeSync(fd);
  }
}
function inventory(folder) {
  const result = Object.create(null);
  function visit(dir) {
    for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
      const file = path.join(dir, e.name);
      const key = path.relative(folder, file).replaceAll("\\", "/");
      check(
        !e.isSymbolicLink() && !/^(?:\.\.|\/)/.test(key),
        "Unexpected package path: " + key,
      );
      if (e.isDirectory()) visit(file);
      else result[key] = sha(file);
    }
  }
  visit(folder);
  return result;
}
function verifyTree(actual, expected, optional = () => false) {
  for (const [entry, hash] of Object.entries(expected)) {
    check(
      Object.hasOwn(actual, entry) && actual[entry] === hash,
      "Missing or modified package member: " + entry,
    );
  }
  for (const entry of Object.keys(actual))
    check(
      Object.hasOwn(expected, entry) || optional(entry),
      "Unexpected package member: " + entry,
    );
}
function resources(dir) {
  verifyPackage(path.join(dir, "app.asar"), true);
  for (const name of ["NOTICE.md", "LICENSE"])
    check(
      sha(path.join(dir, name)) === sha(path.join(root, name)),
      "Outdated notice: " + name,
    );
  for (const item of [
    "ui",
    "Interfaces",
    "interface.json",
    "channels.json",
    "workspace.sqlite",
    "default_app.asar",
  ])
    check(!fs.existsSync(path.join(dir, item)), "Unapproved resource: " + item);
}
function macImage(dmg, work) {
  const mount = path.join(work, "volume");
  fs.mkdirSync(mount);
  run("/usr/bin/hdiutil", ["verify", dmg]);
  run("/usr/bin/hdiutil", [
    "attach",
    "-readonly",
    "-nobrowse",
    "-noautoopen",
    "-mountpoint",
    mount,
    dmg,
  ]);
  try {
    const app = path.join(mount, "Open Bot.app");
    check(
      fs.readlinkSync(path.join(mount, "Applications")) === "/Applications",
      "Missing Applications shortcut.",
    );
    const other = fs
      .readdirSync(mount)
      .filter(
        (n) =>
          ![
            "Open Bot.app",
            "Applications",
            ".fseventsd",
            ".Trashes",
            ".Spotlight-V100",
            ".HFS+ Private Directory Data\r",
            ".VolumeIcon.icns",
            ".DS_Store",
            ".metadata_never_index",
          ].includes(n),
      );
    check(!other.length, "Unexpected disk image contents: " + other.join(", "));
    run("/usr/bin/codesign", [
      "--verify",
      "--deep",
      "--strict",
      '-R=identifier "com.korrizits.openbot"',
      app,
    ]);
    const contents = path.join(app, "Contents");
    const dir = path.join(contents, "Resources");
    resources(dir);
    require("./cliproxy-package.cjs").verifyProxy(dir, "darwin", true);
    run("/usr/bin/codesign", [
      "--verify",
      "--strict",
      path.join(dir, "cliproxy/cli-proxy-api"),
    ]);
    check(
      run("/usr/bin/plutil", [
        "-extract",
        "CFBundleShortVersionString",
        "raw",
        "-o",
        "-",
        path.join(contents, "Info.plist"),
      ]).trim() === version,
      "Mac version mismatch.",
    );
    check(
      run("/usr/bin/lipo", [
        "-archs",
        path.join(contents, "MacOS/Open Bot"),
      ]).trim() === "arm64",
      "Expected Apple Silicon.",
    );
    const reference = path.join(
      build,
      "desktop/public/Open Bot.app/Contents/Resources",
    );
    verifyTree(inventory(dir), inventory(reference));
    const permitted = new Set([
      "Electron-LICENSE",
      "LICENSE",
      "LICENSES.chromium.html",
      "NOTICE.md",
      "OnDevice",
      "OpenBot.icns",
      "PDFText",
      "Voice",
      "app.asar",
      "cliproxy",
    ]);
    for (const file of fs.readdirSync(dir))
      check(
        permitted.has(file) || /^[\w-]+\.lproj$/.test(file),
        "Unexpected Mac resource: " + file,
      );
  } finally {
    run("/usr/bin/hdiutil", ["detach", mount]);
  }
  console.log(
    "✓ Signed Mac app, arm64 version, setup-only resources and disk image",
  );
}
function windowsSetup(exe, work) {
  const tool =
    process.env.SEVENZIP || (process.platform === "win32" ? "7z.exe" : "7zz");
  const output = path.join(work, "windows");
  const record = JSON.parse(
    fs.readFileSync(
      path.join(build, "win-runtime", "installer-inventory.json"),
      "utf8",
    ),
  );
  check(
    record.version === version && record.digest === sha(exe),
    "Rebuild the Windows setup with the current installer inventory.",
  );
  run(tool, ["t", "-bso0", exe]);
  run(tool, ["x", "-y", "-bso0", "-o" + output, exe]);
  const dir = path.join(output, "resources");
  resources(dir);
  require("./cliproxy-package.cjs").verifyProxy(dir, "win32");
  const actual = inventory(output);
  verifyTree(
    actual,
    record.files,
    (name) =>
      name === "Uninstall Open Bot.exe" || name.startsWith("$PLUGINSDIR/"),
  );
  for (const file of [
    "Open Bot.exe",
    "Uninstall Open Bot.exe",
    "resources/Voice.exe",
    "resources/Reader/PDF.js-LICENSE",
    "resources/Reader/cmaps/LICENSE",
    "LICENSE",
    "LICENSES.chromium.html",
  ])
    check(actual[file], "Missing Windows file: " + file);
  const fd = fs.openSync(path.join(output, "Open Bot.exe"), "r");
  try {
    const header = Buffer.alloc(4096);
    fs.readSync(fd, header);
    const offset = header.readUInt32LE(0x3c);
    check(
      header.toString("ascii", offset, offset + 4) === "PE\0\0" &&
        header.readUInt16LE(offset + 4) === 0x8664,
      "Expected x64 executable.",
    );
  } finally {
    fs.closeSync(fd);
  }
  console.log(
    "✓ Windows NSIS integrity, x64 app, PDF reader, voice helper and staged file hashes",
  );
}
function iphone(ipa) {
  run(path.join(root, "ios/Scripts/verify.sh"), [ipa]);
  const plist = run(
    "/usr/bin/unzip",
    ["-p", ipa, "Payload/OpenBot.app/Info.plist"],
    { encoding: null },
  );
  check(
    run(
      "/usr/bin/plutil",
      ["-extract", "CFBundleShortVersionString", "raw", "-o", "-", "-"],
      { input: plist },
    ).trim() === version,
    "iPhone version mismatch.",
  );
  console.log(
    "✓ iPhone device package, version, Live Activity, privacy manifest and signing state",
  );
}
function allowedNames(dir) {
  const names = new Set([...Object.values(packages), sums]);
  for (const item of fs.readdirSync(dir, { withFileTypes: true }))
    check(
      item.isFile() && names.has(item.name),
      "Unexpected release entry: " + item.name,
    );
}
function desktopTarget(platform, arch) {
  if (platform === "win32" && arch === "x64") return "windows";
  if (platform === "darwin" && arch === "arm64") return "mac";
  throw Error("Unsupported desktop verification host.");
}
function main() {
  if (process.argv[2] === "--desktop") {
    const target = desktopTarget(process.platform, process.arch);
    const name = packages[target];
    const source = path.join(release, name);
    check(fs.lstatSync(source).isFile(), "Expected a regular installer file.");
    const before = sha(source);
    const work = fs.mkdtempSync(path.join(build, "verify-"));
    try {
      if (target === "windows") windowsSetup(source, work);
      else macImage(source, work);
      check(sha(source) === before, "Installer changed during verification.");
      const line = before + "  " + name + "\n";
      fs.writeFileSync(source + ".sha256", line);
      console.log(line.trim());
    } finally {
      removeWork(work);
    }
    return;
  }
  check(
    process.platform === "darwin",
    "Check all release artifacts on the packaging Mac.",
  );
  allowedNames(release);
  const work = fs.mkdtempSync(path.join(build, "verify-"));
  const candidates = Object.fromEntries(
    Object.entries(packages).map(([platform, name]) => [
      platform,
      path.join(release, name),
    ]),
  );
  try {
    const prior = new Map(
      Object.values(candidates).map((file) => [file, sha(file)]),
    );
    macImage(candidates.mac, work);
    windowsSetup(candidates.windows, work);
    iphone(candidates.phone);
    allowedNames(release);
    const lines = Object.values(packages)
      .sort()
      .map((name) => {
        const file = path.join(release, name);
        const hash = sha(file);
        check(
          hash === prior.get(file),
          "Package changed during verification: " + name,
        );
        return hash + "  " + name + "\n";
      })
      .join("");
    const temp = path.join(work, "sums-" + randomUUID());
    fs.writeFileSync(temp, lines, { flag: "wx" });
    fs.renameSync(temp, path.join(release, sums));
    console.log(lines.trim());
  } finally {
    removeWork(work);
  }
}
function removeWork(work) {
  // Do not walk or attempt to remove a volume if detaching failed.
  const mount = path.join(work, "volume");
  if (!fs.existsSync(mount) || fs.statSync(mount).dev === fs.statSync(work).dev)
    fs.rmSync(work, { recursive: true, force: true });
}
if (require.main === module) main();
module.exports = {
  inventory,
  sha,
  verifyTree,
  allowedNames,
  packages,
  desktopTarget,
};
