"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { packageDesktop, verifyPackage } = require("./package-app.cjs");
const { prepare, target, buildHelpers } = require("./prepare.cjs");
const manifest = require("./package.json");
const name = manifest.productName;
const id = "com.korrizits.openbot";
const run = (exe, ...args) =>
  execFileSync(exe, args, { stdio: ["ignore", "pipe", "inherit"] });
const join = path.join;
function plist(file, updates, remove = []) {
  const info = JSON.parse(run("plutil", "-convert", "json", "-o", "-", file));
  for (const key of remove) delete info[key];
  Object.assign(info, updates);
  fs.writeFileSync(file, JSON.stringify(info));
  run("plutil", "-convert", "xml1", file);
}
function icon(root, resources) {
  const set = join(root, "OpenBot.iconset");
  fs.mkdirSync(set);
  for (const size of [16, 32, 128, 256, 512])
    for (const scale of [1, 2]) {
      const pixels = String(size * scale);
      run(
        "sips",
        "-s",
        "format",
        "png",
        "-z",
        pixels,
        pixels,
        join(__dirname, "../assets/codex-bot.svg"),
        "--out",
        join(
          set,
          "icon_" + size + "x" + size + (scale === 2 ? "@2x" : "") + ".png",
        ),
      );
    }
  run("iconutil", "-c", "icns", set, "-o", join(resources, "OpenBot.icns"));
}
function rebrandHelpers(frameworks) {
  for (const folder of fs
    .readdirSync(frameworks)
    .filter((v) => v.startsWith("Electron Helper") && v.endsWith(".app"))) {
    const base = folder.slice(0, -4);
    const next = base.replace("Electron", name);
    const contents = join(frameworks, folder, "Contents");
    const suffix = (base.match(/\((\w+)\)/)?.[1] || "main").toLowerCase();
    fs.renameSync(join(contents, "MacOS", base), join(contents, "MacOS", next));
    plist(join(contents, "Info.plist"), {
      CFBundleName: next,
      CFBundleDisplayName: next,
      CFBundleExecutable: next,
      CFBundleIdentifier: id + ".helper." + suffix,
    });
    fs.renameSync(join(frameworks, folder), join(frameworks, next + ".app"));
  }
}
async function build() {
  const setup = process.argv.includes("--release");
  if (setup) buildHelpers();
  else if (process.argv.includes("--from-vendor"))
    await require("./vendor.cjs").prepareFromVendor();
  else prepare(process.env.GROK_BOT_APP);
  const work = fs.mkdtempSync(join(target, "bundle-"));
  const bundle = join(work, name + ".app");
  const dist = join(__dirname, "node_modules/electron/dist");
  const contents = join(bundle, "Contents");
  const resources = join(contents, "Resources");
  const src = join(work, "app");
  const output = setup ? join(target, "public") : target;
  fs.mkdirSync(output, { recursive: true });
  const out = join(output, name + ".app");
  try {
    run("ditto", join(dist, "Electron.app"), bundle);
    fs.renameSync(
      join(contents, "MacOS/Electron"),
      join(contents, "MacOS", name),
    );
    fs.unlinkSync(join(resources, "default_app.asar"));
    fs.rmSync(join(resources, "electron.icns"), { force: true });
    const copy = (from, to) => fs.cpSync(from, to, { recursive: true });
    const hash = await packageDesktop(src, resources, setup);
    const helpers = ["OnDevice", "Voice", "PDFText"];
    for (const file of setup ? helpers : ["ui", ...helpers])
      copy(join(target, file), join(resources, file));
    copy(join(dist, "LICENSE"), join(resources, "Electron-LICENSE"));
    copy(
      join(dist, "LICENSES.chromium.html"),
      join(resources, "LICENSES.chromium.html"),
    );
    icon(work, resources);
    rebrandHelpers(join(contents, "Frameworks"));
    plist(
      join(contents, "Info.plist"),
      {
        CFBundleIdentifier: id,
        CFBundleName: name,
        CFBundleDisplayName: name,
        CFBundleExecutable: name,
        CFBundleVersion: manifest.version,
        CFBundleShortVersionString: manifest.version,
        CFBundleIconFile: "OpenBot.icns",
        LSApplicationCategoryType: "public.app-category.productivity",
        LSMinimumSystemVersion: "26.0",
        ElectronAsarIntegrity: {
          "Resources/app.asar": { algorithm: "SHA256", hash },
        },
        NSAppTransportSecurity: { NSAllowsLocalNetworking: true },
        NSMicrophoneUsageDescription:
          "Record a message when you choose Start listening. Audio stays on this Mac.",
        NSSpeechRecognitionUsageDescription:
          "Transcribe speech on this Mac so you can review it before sending.",
        NSHumanReadableCopyright: setup
          ? "Open Bot contributors"
          : "Open Bot contributors · Private local build",
      },
      [
        "NSAudioCaptureUsageDescription",
        "NSBluetoothAlwaysUsageDescription",
        "NSBluetoothPeripheralUsageDescription",
        "NSCameraUsageDescription",
      ],
    );
    for (const file of [...helpers, "cliproxy/cli-proxy-api"])
      run("codesign", "--force", "--sign", "-", join(resources, file));
    run("codesign", "--deep", "--force", "--sign", "-", bundle);
    run("codesign", "--verify", "--deep", "--strict", bundle);
    const previous = join(work, "previous.app");
    if (fs.existsSync(out)) fs.renameSync(out, previous);
    try {
      fs.renameSync(bundle, out);
    } catch (error) {
      if (fs.existsSync(previous)) fs.renameSync(previous, out);
      throw error;
    }
    if (setup) {
      const final = join(out, "Contents", "Resources");
      if (fs.existsSync(join(final, "ui")))
        throw Error("Public package contains an interface.");
      verifyPackage(join(final, "app.asar"), true);
      console.log("Verified redistributable Mac application:", out);
      if (process.argv.includes("--dmg")) {
        const release = join(__dirname, "../build/release");
        const folder = join(work, "Open Bot");
        fs.mkdirSync(release, { recursive: true });
        fs.mkdirSync(folder);
        run("ditto", out, join(folder, "Open Bot.app"));
        fs.symlinkSync("/Applications", join(folder, "Applications"));
        const output = join(
          release,
          "Open-Bot-" + manifest.version + "-macOS-arm64.dmg",
        );
        run(
          "hdiutil",
          "create",
          "-ov",
          "-volname",
          "Open Bot",
          "-fs",
          "HFS+",
          "-format",
          "UDZO",
          "-srcfolder",
          folder,
          output,
        );
        run("hdiutil", "verify", output);
        console.log("Verified disk image:", output);
      }
    } else console.log("Verified private local application:", out);
  } finally {
    fs.rmSync(work, { recursive: true, force: true });
  }
}
build().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
