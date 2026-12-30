"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs"),
  os = require("node:os"),
  path = require("node:path");
const { execFileSync } = require("node:child_process");

test(
  "Windows speech helper enumerates installed voices and can render offline audio without microphone access",
  { skip: process.platform !== "win32", timeout: 75000 },
  (t) => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "bot-voice-"));
    t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
    const binary = path.join(dir, "Voice.exe");
    const compiler = path.join(
      process.env.SystemRoot,
      "Microsoft.NET/Framework64/v4.0.30319/csc.exe",
    );
    const framework = path.join(
      process.env["ProgramFiles(x86)"],
      "Reference Assemblies/Microsoft/Framework/.NETFramework/v4.8/System.Speech.dll",
    );
    const gac = path.join(
      process.env.SystemRoot,
      "Microsoft.NET/assembly/GAC_MSIL/System.Speech",
    );
    const speech = fs.existsSync(framework)
      ? framework
      : path.join(gac, fs.readdirSync(gac)[0], "System.Speech.dll");
    const opts = { windowsHide: true, timeout: 30000 };
    execFileSync(
      compiler,
      [
        "/nologo",
        "/platform:x64",
        "/reference:System.Web.Extensions.dll",
        "/reference:" + speech,
        "/out:" + binary,
        path.resolve(__dirname, "../native/Voice.cs"),
      ],
      opts,
    );
    const voices = JSON.parse(execFileSync(binary, ["--voices"], opts));
    assert.ok(Array.isArray(voices));
    if (!voices.length) return;
    assert.ok(voices.every((v) => v.id && v.language && v.name));
    const wave = execFileSync(binary, ["--render"], {
      ...opts,
      input: JSON.stringify({ text: "Hello", voice: voices[0].id }),
    });
    assert.equal(wave.toString("ascii", 0, 4), "RIFF");
    assert.equal(wave.toString("ascii", 8, 12), "WAVE");
    assert.ok(wave.length > 44);
  },
);

test(
  "Windows distributable starts with sandboxed setup, no vendor files or user data",
  {
    skip:
      process.platform !== "win32" ||
      !(
        process.env.GITHUB_ACTIONS === "true" ||
        process.env.OPENBOT_TEST_WIN_APP === "1"
      ),
    timeout: 600000,
  },
  async (t) => {
    const { runtime, brand } = require("../windows.cjs");
    const { packageApp } = require("../package-app.cjs");
    const root = fs.mkdtempSync(path.join(os.tmpdir(), "openbot-win-test-"));
    t.after(() =>
      fs.rmSync(root, {
        recursive: true,
        force: true,
        maxRetries: 10,
        retryDelay: 200,
      }),
    );
    const zip = await runtime();
    const dir = path.join(root, "app");
    fs.mkdirSync(dir);
    execFileSync(
      path.join(process.env.SystemRoot, "System32", "tar.exe"),
      ["-xf", zip, "-C", dir],
      { timeout: 100000 },
    );
    // Node alone cannot reproduce Electron keeping a handle to an ASAR
    // open. Exercise the real Windows runtime before branding it.
    const fixture = path.join(root, "fixture");
    const archive = path.join(root, "sample.asar");
    for (const [name, value] of [
      ["dist/renderer/index.html", "sample"],
      ["dist/renderer/assets/app.js", "fixture"],
      ["dist/electron-preload/preload.cjs", "bridge"],
    ]) {
      const file = path.join(fixture, name);
      fs.mkdirSync(path.dirname(file), { recursive: true });
      fs.writeFileSync(file, value);
    }
    const asar = require("@electron/asar");
    await asar.createPackage(fixture, archive);
    const { digest, rendererFiles } = require("../renderer.cjs");
    const env = { ...process.env };
    delete env.ELECTRON_RUN_AS_NODE;
    execFileSync(
      path.join(dir, "electron.exe"),
      [
        path.join(__dirname, "windows-import.cjs"),
        root,
        require("../verify-release.cjs").sha(archive),
        digest(rendererFiles(archive, asar)),
      ],
      { timeout: 60000, windowsHide: true, env },
    );
    const exe = path.join(dir, "Open Bot.exe");
    // Launch the customized binary we ship, including the edited PE resources.
    await brand(dir);
    const attributes = JSON.parse(
      execFileSync(
        path.join(
          process.env.SystemRoot,
          "System32",
          "WindowsPowerShell",
          "v1.0",
          "powershell.exe",
        ),
        [
          "-NoLogo",
          "-NoProfile",
          "-NonInteractive",
          "-Command",
          "[Diagnostics.FileVersionInfo]::GetVersionInfo($env:OPENBOT_EXE) | Select-Object ProductName,FileDescription,OriginalFilename,ProductVersion | ConvertTo-Json -Compress",
        ],
        {
          env: { ...process.env, OPENBOT_EXE: exe },
          windowsHide: true,
          timeout: 30000,
        },
      ),
    );
    assert.equal(attributes.ProductName, "Open Bot");
    assert.equal(attributes.FileDescription, "Open Bot");
    assert.equal(attributes.OriginalFilename, "Open Bot.exe");
    assert.equal(attributes.ProductVersion, require("../package.json").version);
    fs.unlinkSync(path.join(dir, "resources", "default_app.asar"));
    await packageApp(
      path.join(root, "source"),
      path.join(dir, "resources"),
      true,
    );
    const checkSetup = (executable) => {
      const output = execFileSync(
        process.execPath,
        [path.join(__dirname, "setup.cjs")],
        {
          timeout: 200000,
          encoding: "utf8",
          env: {
            ...process.env,
            OPENBOT_TEST_EXECUTABLE: executable,
            OPENBOT_TEST_DOWNLOAD: "0",
            OPENBOT_TEST_SOURCE: "",
            // This fixture only packages the setup screen, without Qwen or UI assets.
            OPENBOT_TEST_WIN_OFFLINE: "0",
          },
        },
      );
      assert.match(
        output,
        /Fresh package, canceled picker and invalid local copy/,
      );
    };
    checkSetup(exe);

    // Only the ephemeral hosted Windows runner may install into the real
    // per-user program directory. Local tests launch a disposable copy.
    if (hostedWindows()) {
      await t.test(
        "Per-user installer, upgrade, native launch and selective removal",
        async () => {
          await checkInstaller(root, dir, checkSetup);
        },
      );
    }
  },
);

function hostedWindows() {
  return (
    process.platform === "win32" &&
    process.env.GITHUB_ACTIONS === "true" &&
    process.env.RUNNER_OS === "Windows" &&
    process.env.RUNNER_ENVIRONMENT === "github-hosted"
  );
}

async function checkInstaller(root, source, checkSetup) {
  assert.ok(hostedWindows());
  const { installerScript } = require("../windows.cjs");
  const { createHash } = require("node:crypto");
  const { setTimeout: pause } = require("node:timers/promises");
  const installed = path.join(
    process.env.LOCALAPPDATA,
    "Programs",
    "Open Bot Desktop",
  );
  const program = path.join(installed, "Open Bot.exe");
  const uninstaller = path.join(installed, "Uninstall Open Bot.exe");
  const sentinel = path.join(installed, "preserve-local-file.txt");
  const system = path.join(process.env.SystemRoot, "System32");
  const options = { timeout: 90000, windowsHide: true, encoding: "utf8" };
  const reg = path.join(system, "reg.exe");
  const key =
    "HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\OpenBotDesktop";
  const registration = () =>
    require("node:child_process").spawnSync(
      reg,
      ["query", key, "/reg:64"],
      options,
    );
  assert.equal(fs.existsSync(installed), false);
  assert.equal(registration().status, 1);

  // Use the portable NSIS archive from the publisher. Check the pinned
  // digest before extracting anything or invoking the compiler.
  const zip = path.join(root, "nsis.zip");
  execFileSync(
    path.join(system, "curl.exe"),
    [
      "--proto",
      "=https",
      "--proto-redir",
      "=https",
      "--fail",
      "--silent",
      "--show-error",
      "--location",
      "--retry",
      "2",
      "--max-time",
      "45",
      "--max-filesize",
      "2363925",
      "https://downloads.sourceforge.net/project/nsis/NSIS%203/3.13/nsis-3.13.zip",
      "--output",
      zip,
    ],
    options,
  );
  assert.equal(
    createHash("sha256").update(fs.readFileSync(zip)).digest("hex"),
    "ba63dffc4410ee89193e1cb5a41989991bd77c61068da17e3156d136b7b0b3d8",
  );
  execFileSync(path.join(system, "tar.exe"), ["-xf", zip, "-C", root], options);
  const setup = path.join(root, "Setup.exe");
  const script = path.join(root, "setup.nsi");
  fs.writeFileSync(script, installerScript(source, setup));
  execFileSync(path.join(root, "nsis-3.13", "makensis.exe"), ["/V2", script], {
    ...options,
    timeout: 300000,
  });
  const install = () => execFileSync(setup, ["/S"], options);
  try {
    install();
    assert.ok(fs.existsSync(program));
    assert.ok(fs.existsSync(uninstaller));
    const registered = registration();
    assert.equal(registered.status, 0);
    assert.ok(registered.stdout.includes(require("../package.json").version));
    fs.writeFileSync(sentinel, "private document", { flag: "wx" });
    install();
    assert.equal(fs.readFileSync(sentinel, "utf8"), "private document");
    assert.deepEqual(
      fs.readFileSync(path.join(installed, "resources", "app.asar")),
      fs.readFileSync(path.join(source, "resources", "app.asar")),
    );
    checkSetup(program);
  } finally {
    if (fs.existsSync(uninstaller)) {
      // The Electron window may close before all of its child processes
      // release the installed binary. NSIS aborts on a busy executable.
      execFileSync(
        path.join(system, "WindowsPowerShell", "v1.0", "powershell.exe"),
        [
          "-NoProfile",
          "-NonInteractive",
          "-Command",
          "Get-Process | Where-Object { $_.ProcessName -eq 'Open Bot' -and $_.Path -eq $env:OPENBOT_EXE } | Wait-Process -Timeout 30 -ErrorAction Stop",
        ],
        { ...options, env: { ...process.env, OPENBOT_EXE: program } },
      );
      execFileSync(uninstaller, ["/S"], options);
      // The original NSIS process starts a temporary copy and exits.
      // Check the entire uninstall contract before declaring it finished.
      for (let i = 0; i < 240; i++) {
        const remaining = fs.readdirSync(installed);
        if (
          remaining.length === 1 &&
          remaining[0] === path.basename(sentinel) &&
          registration().status === 1
        )
          break;
        await pause(250);
      }
    }
  }
  assert.equal(registration().status, 1);
  assert.deepEqual(fs.readdirSync(installed), ["preserve-local-file.txt"]);
  assert.equal(fs.readFileSync(sentinel, "utf8"), "private document");
  fs.unlinkSync(sentinel);
  fs.rmdirSync(installed);
}
