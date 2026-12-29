"use strict";
const mac = Object.freeze({
  platform: "darwin-arm64",
  version: "1.16.0",
  url: "https://downloads.cursor.com/grokbot/stable/darwin-arm64/1.16.0/Grok_Bot_1.16.0.dmg",
  channel:
    "https://api2.cursor.sh/updates/download/stable/darwin-arm64/grok-bot-bd824e1890d8b96f",
  size: 188207830,
  digest: "8d7e200e2ea8fbc39f49432053ed5cc62378cd805fa07ec985b92617afe5d1b1",
  archive: "228b8704aa03ca214c8b8b4734b1c2a99386ea37f3cd99e09f23b44f66bd0cce",
  renderer: "5c2da6b9e78f48759457c245e2f8dcfac93d305a2f036be1206b1aa8c2bce0e9",
});
const windows = Object.freeze({
  platform: "win32-x64",
  version: "1.16.0",
  url: "https://downloads.cursor.com/grokbot/stable/win32-x64/1.16.0/Grok_Bot_1.16.0_Setup.exe",
  channel:
    "https://api2.cursor.sh/updates/download/stable/win32-x64/grok-bot-cf55d121b6d17368",
  size: 135901216,
  digest: "5f4df5e0957e488063640467fed819f42b239e15397a9acb5fde01d09d9324d8",
  // The approved installer embeds this single, uncompressed NSIS member.
  payload: Object.freeze({
    offset: 507723,
    size: 134976194,
    digest: "73af9c9c607f9a1788bd366872d16369eaaccfb4bf9a1c6f70b08c77648abf3c",
  }),
  archive: "5976e33501f88a52618b3c5438039772a87504ef94fdabdd6ca30e6a5a503399",
  renderer: "3768f1106cc1b451da34e5ef92e79a22a65a0dfd037363c2204d9a50f53b7fb1",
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
module.exports = { mac, windows, targetFor, versionFromLocation, checkRelease };
