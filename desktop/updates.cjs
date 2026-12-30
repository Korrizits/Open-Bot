"use strict";
const fs = require("node:fs"),
  path = require("node:path"),
  crypto = require("node:crypto");
const { spawn } = require("node:child_process");
const keyPem =
  "-----BEGIN PUBLIC KEY-----\nMCowBQYDK2VwAyEA3hyyVBBePJzA8LJJBO3Q1M4U31dJ7l45Df5r2Ng80hs=\n-----END PUBLIC KEY-----";
const repo = "Korrizits/Open-Bot";
const stable = /^(0|[1-9]\d{0,6})\.(0|[1-9]\d{0,6})\.(0|[1-9]\d{0,6})$/;
function newer(next, current) {
  if (!stable.test(next) || !stable.test(current)) return false;
  const a = next.split("."),
    b = current.split(".");
  for (let i = 0; i < 3; i++)
    if (a[i] !== b[i]) return Number(a[i]) > Number(b[i]);
  return false;
}
async function receive(fetcher, url, limit, write, signal) {
  const response = await fetcher(url, {
    credentials: "omit",
    signal: AbortSignal.any([
      signal,
      AbortSignal.timeout(write ? 1800000 : 30000),
    ]),
  });
  if (!response.ok || !response.body) throw Error("Update unavailable");
  let total = 0;
  const buffers = [];
  for await (const chunk of response.body) {
    if ((total += chunk.length) > limit) throw Error("Oversized update");
    if (write) await write(chunk);
    else buffers.push(chunk);
  }
  if (!total) throw Error("Empty update");
  if (!write) return Buffer.concat(buffers);
}
async function check({
  dir,
  current,
  platform = process.platform,
  fetcher = fetch,
  key = keyPem,
  signal = new AbortController().signal,
}) {
  const meta = JSON.parse(
    await receive(
      fetcher,
      "https://api.github.com/repos/" + repo + "/releases/latest",
      524288,
      null,
      signal,
    ),
  );
  if (
    meta.draft !== false ||
    meta.prerelease !== false ||
    !meta.tag_name?.startsWith("v")
  )
    return null;
  const version = meta.tag_name.slice(1);
  if (!newer(version, current)) return null;
  if (!["win32", "darwin"].includes(platform)) throw Error("Unsupported OS");
  const name =
    "Open-Bot-" +
    version +
    "-" +
    (platform === "win32" ? "Windows-x64-Setup.exe" : "macOS-arm64.dmg");
  const base =
    "https://github.com/" + repo + "/releases/download/v" + version + "/";
  const sums = await receive(
    fetcher,
    base + "SHA256SUMS.txt",
    4096,
    null,
    signal,
  );
  const signature = await receive(
    fetcher,
    base + "SHA256SUMS.txt.sig",
    64,
    null,
    signal,
  );
  if (!crypto.verify(null, sums, key, signature))
    throw Error("Invalid signature");
  const matches = sums
    .toString()
    .split(/\r?\n/)
    .filter((line) => line.slice(64) === "  " + name);
  if (matches.length !== 1 || !/^[a-f0-9]{64}  /.test(matches[0]))
    throw Error("Missing signed installer");
  const hash = matches[0].slice(0, 64);
  fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
  const work = fs.mkdtempSync(path.join(dir, "pending-")),
    file = path.join(work, name);
  try {
    const digest = crypto.createHash("sha256");
    const fd = await fs.promises.open(file, "wx", 0o600);
    try {
      await receive(
        fetcher,
        base + name,
        2 * 1024 ** 3,
        async (chunk) => {
          digest.update(chunk);
          await fd.writeFile(chunk);
        },
        signal,
      );
    } finally {
      await fd.close();
    }
    if (digest.digest("hex") !== hash) throw Error("Incorrect update checksum");
    return { version, file, hash };
  } catch (error) {
    fs.rmSync(work, { recursive: true, force: true });
    throw error;
  }
}
// Use fixed programs and pass paths as data, never as script source.
const windows = String.raw`
$ErrorActionPreference='Stop'
Wait-Process -Id ([int]$env:OB_PID) -Timeout 120 -ErrorAction SilentlyContinue
if(Get-Process -Id ([int]$env:OB_PID) -ErrorAction SilentlyContinue){exit 1}
$file=[IO.File]::OpenRead($env:OB_FILE)
$sha=[Security.Cryptography.SHA256]::Create()
try {
  $hash=[BitConverter]::ToString($sha.ComputeHash($file)).Replace('-','')
  if($hash -ne $env:OB_HASH){exit 1}
  $p=Start-Process -FilePath $env:OB_FILE -ArgumentList '/S' -Wait -PassThru -WindowStyle Hidden
} finally {
  $file.Dispose()
  $sha.Dispose()
}
if($p.ExitCode -ne 0){exit 1}
Remove-Item -LiteralPath $env:OB_FILE
`;
const mac = String.raw`
set -eu
for n in {1..120}; do kill -0 "$OB_PID" 2>/dev/null || break; sleep 1; done
if kill -0 "$OB_PID" 2>/dev/null; then exit 1; fi
actual=$(/usr/bin/shasum -a 256 "$OB_FILE")
[[ "$actual" == "$OB_HASH  "* ]] || exit 1
work=$(/usr/bin/mktemp -d "$(dirname "$OB_APP")/.OpenBotUpdate.XXXXXX")
mkdir "$work/mount"
/usr/bin/hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$work/mount" "$OB_FILE" >/dev/null
trap '/usr/bin/hdiutil detach "$work/mount" >/dev/null' EXIT
/usr/bin/ditto "$work/mount/Open Bot.app" "$work/new.app"
/usr/bin/codesign --verify --deep --strict "$work/new.app"
[[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$work/new.app/Contents/Info.plist")" == com.korrizits.openbot ]]
[[ "$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$work/new.app/Contents/Info.plist")" == "$OB_VERSION" ]]
/usr/bin/hdiutil detach "$work/mount" >/dev/null
trap - EXIT
mv "$OB_APP" "$work/previous.app"
if ! mv "$work/new.app" "$OB_APP"; then mv "$work/previous.app" "$OB_APP"; exit 1; fi
rm -rf "$work/previous.app"
rmdir "$work/mount" "$work"
rm "$OB_FILE"
`;
function installCommand(update, platform, bundle) {
  const env = {
    ...process.env,
    OB_PID: String(process.pid),
    OB_FILE: update.file,
    OB_HASH: update.hash,
    OB_VERSION: update.version,
    OB_APP: bundle,
  };
  if (platform === "win32") {
    // A parent PowerShell Core session can export an incompatible module path.
    for (const key of Object.keys(env))
      if (key.toLowerCase() === "psmodulepath") delete env[key];
    return [
      path.join(
        process.env.SystemRoot || "C:\\Windows",
        "System32",
        "WindowsPowerShell",
        "v1.0",
        "powershell.exe",
      ),
      ["-NoProfile", "-NonInteractive", "-Command", windows],
      env,
    ];
  }
  if (platform !== "darwin" || !bundle.endsWith("/Open Bot.app"))
    throw Error("Install Open Bot in Applications first");
  return ["/bin/bash", ["-c", mac], env];
}
function install(update) {
  const [program, args, env] = installCommand(
    update,
    process.platform,
    path.resolve(process.execPath, "../../.."),
  );
  const child = spawn(program, args, {
    cwd: path.dirname(update.file),
    detached: true,
    windowsHide: true,
    stdio: "ignore",
    env,
  });
  child.on("error", () =>
    console.warn("Unable to launch the Open Bot update."),
  );
  child.unref();
}
module.exports = { check, install, installCommand, newer, keyPem };
