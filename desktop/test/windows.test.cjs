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
    const output = execFileSync(
      process.execPath,
      [path.join(__dirname, "setup.cjs")],
      {
        timeout: 200000,
        encoding: "utf8",
        env: {
          ...process.env,
          OPENBOT_TEST_EXECUTABLE: exe,
          OPENBOT_TEST_DOWNLOAD: "0",
          OPENBOT_TEST_SOURCE: "",
        },
      },
    );
    assert.match(
      output,
      /Fresh package, canceled picker and invalid local copy/,
    );
  },
);
