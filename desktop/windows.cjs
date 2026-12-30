"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { createHash } = require("node:crypto");
const { pipeline } = require("node:stream/promises");
const { packageDesktop, verifyPackage } = require("./package-app.cjs");
const { stageReader } = require("./pdf/package.cjs");
const manifest = require("./package.json");
const { version } = manifest;
const electron = manifest.devDependencies.electron;
const build = path.join(__dirname, "../build");
const cache = path.join(build, "win-runtime");
const release = path.join(build, "release");
const filename = "electron-v" + electron + "-win32-x64.zip";
const icon = path.join(__dirname, "../assets/codex-bot.ico");
const exe = "Open Bot.exe";
const run = (command, args, opts = {}) =>
  execFileSync(command, args, { stdio: "inherit", windowsHide: true, ...opts });
async function runtime() {
  fs.mkdirSync(cache, { recursive: true });
  const zip = path.join(cache, filename);
  // Keep CI runnable from the root lockfile, without installing a second
  // dependency tree. This digest is also in Electron's distributed checksums.
  const expected = {
    "electron-v45.8.2-win32-x64.zip":
      "995589212d0daceb6e37e828dcc565765c343aba9bf2b7acbc4f912c8b1be3b3",
  }[filename];
  if (!expected || !/^[a-f0-9]{64}$/.test(expected))
    throw Error("Missing runtime digest.");
  if (!fs.existsSync(zip)) {
    const url =
      "https://github.com/electron/electron/releases/download/v" +
      electron +
      "/" +
      filename;
    const res = await fetch(url, {
      signal: AbortSignal.timeout(420000),
      credentials: "omit",
    });
    if (!res.ok || !res.url.startsWith("https://"))
      throw Error("Could not fetch the pinned Electron runtime.");
    const temp = fs.mkdtempSync(path.join(cache, "runtime-"));
    try {
      const local = path.join(temp, filename);
      await pipeline(res.body, fs.createWriteStream(local, { flags: "wx" }));
      fs.renameSync(local, zip);
    } finally {
      fs.rmSync(temp, { recursive: true, force: true });
    }
  }
  const hash = createHash("sha256");
  for await (const chunk of fs.createReadStream(zip)) hash.update(chunk);
  if (hash.digest("hex") !== expected)
    throw Error(
      "Windows Electron archive did not pass verification. Remove the cached zip and try again.",
    );
  return zip;
}
async function brand(out) {
  const { NtExecutable, NtExecutableResource } = await import("pe-library");
  const { Data, Resource } = await import("resedit");
  const file = path.join(out, "electron.exe");
  // This is a new application built from the open-source Electron runtime.
  // It must not retain Electron's original executable signature after branding.
  const binary = NtExecutable.from(fs.readFileSync(file), { ignoreCert: true });
  const resources = NtExecutableResource.from(binary);
  const icons = Data.IconFile.from(fs.readFileSync(icon)).icons.map(
    (i) => i.data,
  );
  for (const group of Resource.IconGroupEntry.fromEntries(resources.entries))
    Resource.IconGroupEntry.replaceIconsForResource(
      resources.entries,
      group.id,
      group.lang,
      icons,
    );
  const parts = version.split(".").map(Number);
  for (const info of Resource.VersionInfo.fromEntries(resources.entries)) {
    info.setFileVersion(...parts, 0, 1033);
    info.setProductVersion(...parts, 0, 1033);
    info.setStringValues(
      { lang: 1033, codepage: 1200 },
      {
        FileDescription: "Open Bot",
        ProductName: "Open Bot",
        // Keep the fixed PE numbers four-part and display the release tag.
        FileVersion: version,
        ProductVersion: version,
        CompanyName: "Open Bot contributors",
        InternalName: "Open Bot",
        OriginalFilename: exe,
        LegalCopyright: "Open Bot contributors",
      },
    );
    info.outputToResourceEntries(resources.entries);
  }
  resources.outputResource(binary);
  fs.writeFileSync(path.join(out, exe), Buffer.from(binary.generate()));
  fs.unlinkSync(file);
}
function voice(resources) {
  const artifacts = path.join(build, "voice-compiler");
  run("dotnet", [
    "build",
    path.join(__dirname, "native/Voice.csproj"),
    "--configuration",
    "Release",
    "--artifacts-path",
    artifacts,
    "-m:1",
  ]);
  const dir = path.join(artifacts, "bin/Voice/release");
  for (const file of ["Voice.exe", "Voice.exe.config"])
    fs.copyFileSync(path.join(dir, file), path.join(resources, file));
}
function uninstaller(out) {
  const files = [],
    dirs = [];
  function visit(dir) {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const file = path.join(dir, entry.name);
      const relative = path.relative(out, file).replaceAll("/", "\\");
      if (/["$\r\n]/.test(relative) || entry.isSymbolicLink())
        throw Error("Unexpected Windows file.");
      if (entry.isDirectory()) {
        visit(file);
        dirs.push('  RMDir "$INSTDIR\\' + relative + '"');
      } else if (relative !== exe)
        files.push('  Delete "$INSTDIR\\' + relative + '"');
    }
  }
  visit(out);
  return [...files, ...dirs].join("\n");
}
function installerScript(out, output) {
  const variables = {
    VERSION: version,
    OUT: output,
    FILES: path.join(out, "*"),
    ICON: icon,
    DELETE: uninstaller(out),
  };
  const input = fs.readFileSync(path.join(__dirname, "windows.nsi"), "utf8");
  const generated = input.replace(/@([A-Z]+)@/g, (_, key) => {
    if (
      !variables[key] ||
      (key !== "DELETE" && /["$\r\n]/.test(variables[key]))
    )
      throw Error("Use a simple build path for NSIS.");
    return variables[key];
  });
  return "\ufeff" + generated;
}
function compile(out, work) {
  const output = path.join(
    release,
    "Open-Bot-" + version + "-Windows-x64-Setup.exe",
  );
  const script = path.join(work, "package.nsi");
  fs.writeFileSync(script, installerScript(out, output));
  run(process.env.MAKENSIS || "makensis", [
    process.platform === "win32" ? "/V2" : "-V2",
    script,
  ]);
  if (fs.statSync(output).size < 50000000) throw Error("Incomplete installer.");
  const { inventory, sha } = require("./verify-release.cjs");
  const record = { version, digest: sha(output), files: inventory(out) };
  fs.writeFileSync(
    path.join(cache, "installer-inventory.json"),
    JSON.stringify(record),
  );
  console.log("Windows installer:", output);
}
async function buildWindows(args) {
  if (args.length && (args.length !== 1 || args[0] !== "--offline"))
    throw Error("Usage: node desktop/windows.cjs [--offline]");
  const zip = await runtime();
  fs.mkdirSync(release, { recursive: true });
  const work = fs.mkdtempSync(path.join(cache, "stage-"));
  const out = path.join(work, "Open Bot");
  try {
    fs.mkdirSync(out);
    run(process.platform === "win32" ? "tar.exe" : "/usr/bin/tar", [
      "-xf",
      zip,
      "-C",
      out,
    ]);
    const resources = path.join(out, "resources");
    fs.unlinkSync(path.join(resources, "default_app.asar"));
    await packageDesktop(path.join(work, "app"), resources, true);
    stageReader(resources);
    if (args.includes("--offline"))
      await require("./offline-package.cjs").stageOffline(resources);
    voice(resources);
    await brand(out);
    verifyPackage(path.join(resources, "app.asar"), true);
    if (fs.existsSync(path.join(resources, "ui")))
      throw Error("Unexpected interface in Windows package.");
    compile(out, work);
  } finally {
    fs.rmSync(work, {
      recursive: true,
      force: true,
      maxRetries: 4,
      retryDelay: 250,
    });
  }
}
if (require.main === module)
  buildWindows(process.argv.slice(2)).catch((e) => {
    console.error(e.message);
    process.exitCode = 1;
  });
module.exports = { runtime, brand, uninstaller, installerScript };
