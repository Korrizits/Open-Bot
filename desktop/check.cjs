"use strict";
const { execFileSync } = require("node:child_process");
const { readdirSync } = require("node:fs");
const path = require("node:path");

function check(dir) {
  for (const item of readdirSync(dir, { withFileTypes: true })) {
    const file = path.join(dir, item.name);
    if (item.isDirectory() && item.name !== "node_modules") check(file);
    if (!item.isFile()) continue;
    if (/\.[cm]?js$/.test(file))
      execFileSync(process.execPath, ["--check", file], { stdio: "inherit" });
    if (file.endsWith(".swift") && process.platform === "darwin")
      execFileSync(
        "xcrun",
        [
          "swiftc",
          "-typecheck",
          "-parse-as-library",
          "-target",
          "arm64-apple-macos26.0",
          file,
        ],
        { stdio: "inherit" },
      );
  }
}
check(__dirname);
