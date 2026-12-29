"use strict";
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const { createHash } = require("node:crypto");
const asar = require("@electron/asar");

const version = "1.15.1";
const digest =
  "51f476c6c6733b78353c9701fe4b2364f2fb8f25ca3f59c2bd09dcba2a602e60";
const target = path.resolve(__dirname, "../build/desktop");
function prepare(source = "/Applications/Grok Bot.app") {
  if (process.platform !== "darwin" || process.arch !== "arm64")
    throw Error("Building this desktop target requires an Apple Silicon Mac.");
  const file = path.join(source, "Contents/Resources/app.asar");
  if (!fs.existsSync(file))
    throw Error(
      "Select your installed Grok Bot " + version + " with GROK_BOT_APP.",
    );
  execFileSync("codesign", [
    "--verify",
    "--deep",
    "--strict",
    '-R=identifier "com.anysphere.sand" and anchor apple generic and certificate leaf[subject.OU] = "DCNK4UB866"',
    source,
  ]);
  if (
    createHash("sha256").update(fs.readFileSync(file)).digest("hex") !== digest
  )
    throw Error(
      "This renderer has not been reviewed. Expected Grok Bot " +
        version +
        ". No files changed.",
    );
  fs.mkdirSync(target, { recursive: true, mode: 0o700 });
  const tmp = fs.mkdtempSync(path.join(target, "ui-"));
  try {
    // Only the desktop web UI and its sandbox API definitions are needed.
    // Never start a vendor executable, copy user data, or modify the supplied app.
    for (const item of asar.listPackage(file)) {
      const match = item.match(
        /^\/dist\/renderer\/(index\.html|assets\/[a-zA-Z0-9_.-]+\.(?:js|mjs|css|woff2|png|svg|webp|jpg|wasm))$/,
      );
      if (!match) continue;
      const out = path.join(tmp, match[1]);
      fs.mkdirSync(path.dirname(out), { recursive: true });
      fs.writeFileSync(out, asar.extractFile(file, item.slice(1)));
    }
    const api = asar
      .extractFile(file, "dist/electron-preload/preload.cjs")
      .toString();
    const edges = Array.from(
      api.matchAll(/\w+\("([\w-]+)",!0,(\["[^\]]+\])/g),
      ([, edge, defs]) => [
        edge,
        JSON.parse(defs).filter((x) => typeof x === "string"),
      ],
    );
    if (
      !edges.find(
        ([name, defs]) => name === "main" && defs.includes("getThemeState"),
      ) ||
      !fs.existsSync(path.join(tmp, "index.html"))
    )
      throw Error("Incomplete renderer.");
    fs.writeFileSync(path.join(tmp, "channels.json"), JSON.stringify(edges));
    // Route only bytes from a File the renderer already possesses. No arbitrary host path IPC.
    const stage = "stageAttachmentFile:(c,h)=>xn(m,c,h)";
    if (!api.includes(stage)) throw Error("Unknown attachment contract.");
    fs.writeFileSync(
      path.join(tmp, "preload.cjs"),
      api.replace(
        stage,
        "stageAttachmentFile:async(c,h)=>h instanceof Blob && h.size<=8388608?m.stageBytes(c,new Uint8Array(await h.arrayBuffer())):{ok:false,reason:'too-large'}",
      ) +
        "\n;" +
        fs.readFileSync(path.join(__dirname, "controls.js"), "utf8"),
    );
    fs.rmSync(path.join(target, "ui"), { recursive: true, force: true });
    fs.renameSync(tmp, path.join(target, "ui"));
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
  for (const name of ["OnDevice", "Voice"])
    execFileSync(
      "xcrun",
      [
        "swiftc",
        "-parse-as-library",
        "-target",
        "arm64-apple-macos26.0",
        path.join(__dirname, "native", name + ".swift"),
        "-o",
        path.join(target, name),
      ],
      { stdio: "inherit" },
    );
  console.log(
    "Prepared a private desktop build from Grok Bot " +
      version +
      ". Keep generated files local.",
  );
}
if (require.main === module) prepare(process.env.GROK_BOT_APP);
module.exports = { prepare, target };
