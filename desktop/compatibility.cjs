"use strict";
const mac = Object.freeze({
  platform: "darwin-arm64",
  version: "1.16.1",
  url: "https://downloads.cursor.com/grokbot/stable/darwin-arm64/1.16.1/Grok_Bot_1.16.1.dmg",
  channel:
    "https://api2.cursor.sh/updates/download/stable/darwin-arm64/grok-bot-bd824e1890d8b96f",
  size: 188203834,
  digest: "7eabc01fe7e70b836dae49dcb8306f60b911cab474465af775f28bdb64a3418f",
  archive: "50e460a03023cf421f9aae79b705f2ca022d5522aa7dacd2ad5f292df6f78438",
  renderer: "4cc0f7f999e925a654c053bb6652250c3096c519ae8cfa7f9b082ec016f6db85",
});
const windows = Object.freeze({
  platform: "win32-x64",
  version: "1.16.1",
  url: "https://downloads.cursor.com/grokbot/stable/win32-x64/1.16.1/Grok_Bot_1.16.1_Setup.exe",
  channel:
    "https://api2.cursor.sh/updates/download/stable/win32-x64/grok-bot-cf55d121b6d17368",
  size: 135894256,
  digest: "ae29149cc863627673728542fbab901b51785bc3cee2e2550fb2414e71ad6350",
  // The approved installer embeds this single, uncompressed NSIS member.
  payload: Object.freeze({
    offset: 507725,
    size: 134969185,
    digest: "205a4267111700bccffe45fe797d1f0440dbe5eaf0e91aa86d0c7dad873e0a8c",
  }),
  archive: "c72c16844377668bebbf9dafee4c54674fabf5ff468c5672da983bdcac1d183e",
  renderer: "75256c36be10a78fff1bca6c1b2004b51c0e9f1cbc05026f799383077acc81c7",
});
function targetFor(platform = process.platform, arch = process.arch) {
  const target = [mac, windows].find(
    (t) => t.platform === platform + "-" + arch,
  );
  if (!target) throw Error("Choose the Apple Silicon or Windows x64 build.");
  return target;
}
function versionFromLocation(target, location) {
  const url = new URL(location);
  if (
    url.origin !== "https://downloads.cursor.com" ||
    url.username ||
    url.password ||
    url.hash ||
    url.search
  )
    throw Error("Unrecognized download host.");
  const prefix = "/grokbot/stable/" + target.platform + "/";
  const version = url.pathname.slice(prefix.length).split("/")[0];
  if (
    !/^\d{1,4}\.\d{1,4}\.\d{1,4}$/.test(version) ||
    target.url.replaceAll(target.version, version) !== url.href
  )
    throw Error("Unrecognized release URL.");
  return version;
}
async function checkRelease(target, request = fetch) {
  const res = await request(target.channel, {
    method: "HEAD",
    redirect: "manual",
    signal: AbortSignal.timeout(15000),
    credentials: "omit",
  });
  if (![301, 302, 303, 307, 308].includes(res.status))
    throw Error("The vendor did not return a release version.");
  return versionFromLocation(target, res.headers.get("location"));
}
function desktopRelease(releases, target) {
  const suffix =
    target === windows ? "Windows-x64-Setup.exe" : "macOS-arm64.dmg";
  for (const release of releases) {
    if (release.draft || release.prerelease) continue;
    const match = /^(?:desktop-)?v(\d+\.\d+\.\d+)$/.exec(release.tag_name);
    if (
      match &&
      release.assets?.some(
        (asset) => asset.name === "Open-Bot-" + match[1] + "-" + suffix,
      )
    )
      return match[1];
  }
  throw Error("No release found for this desktop.");
}
if (require.main === module) {
  (async () => {
    for (const t of [mac, windows]) {
      const stable = await checkRelease(t);
      console.log(t.platform, "· stable", stable, "· reviewed", t.version);
      if (stable !== t.version) process.exitCode = 1;
    }
  })().catch((e) => {
    console.error(e.message);
    process.exitCode = 1;
  });
}
module.exports = {
  mac,
  windows,
  targetFor,
  versionFromLocation,
  checkRelease,
  desktopRelease,
};
