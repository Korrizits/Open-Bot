"use strict";
const fs = require("node:fs"),
  os = require("node:os"),
  path = require("node:path");
const assert = require("node:assert/strict");
const { _electron } = require("playwright-core");
const { targetFor } = require("../compatibility.cjs");
const target = targetFor();
const windows = process.platform === "win32";
const executablePath =
  process.env.OPENBOT_TEST_EXECUTABLE ||
  path.resolve(
    __dirname,
    "../../build/desktop/public/Open Bot.app/Contents/MacOS/Open Bot",
  );
const local = process.env.OPENBOT_TEST_SOURCE;
const download = process.env.OPENBOT_TEST_DOWNLOAD === "1";
const offline = windows && process.env.OPENBOT_TEST_WIN_OFFLINE === "1";
async function testSetup() {
  if (offline && (!local || download))
    throw Error("Use OPENBOT_TEST_SOURCE without downloads for offline setup.");
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "openbot-install-"));
  const profile = path.join(
    root,
    windows ? "" : "Library/Application Support",
    "Open Bot Desktop",
  );
  const env = {
    ...process.env,
    HOME: root,
    CFFIXED_USER_HOME: root,
    ...(windows
      ? { APPDATA: root, LOCALAPPDATA: root, USERPROFILE: root }
      : {}),
  };
  // Editors built on Electron can export this flag to their child shells.
  // The packaged app must start as a desktop application in this test.
  delete env.ELECTRON_RUN_AS_NODE;
  const args = windows ? ["--user-data-dir=" + profile] : [];
  let app, p;
  async function start() {
    app = await _electron.launch({
      executablePath,
      args,
      env,
      timeout: 120000,
    });
    p = await app.firstWindow({ timeout: 90000 });
    assert.equal(await app.evaluate(({ app }) => app.isPackaged), true);
    assert.equal(
      fs.realpathSync(await app.evaluate(({ app }) => app.getPath("userData"))),
      fs.realpathSync(profile),
    );
    p.setDefaultTimeout(30000);
  }
  async function localFile(file) {
    await app.evaluate(({ dialog }, file) => {
      dialog.showOpenDialog = async () =>
        file
          ? { canceled: false, filePaths: [file] }
          : { canceled: true, filePaths: [] };
    }, file);
    await p.locator("#local").click();
  }
  async function complete() {
    const [chat] = await Promise.all([
      app.waitForEvent("window", { timeout: 340000 }),
      download
        ? p.locator("#download").click()
        : localFile(path.resolve(local)),
    ]);
    p = chat;
    await p
      .getByLabel("Prompt", { exact: true })
      .first()
      .waitFor({ timeout: 90000 });
  }
  try {
    await start();
    await p.locator("#explain").filter({ hasText: target.version }).waitFor();
    const begin = p.getByRole("button", { name: "Get started", exact: true });
    await begin.waitFor();
    assert.equal(await begin.isEnabled(), true);
    const disclosure = await p.locator("#explain").innerText();
    assert.ok(disclosure.includes(Math.ceil(target.size / 1000000) + " MB"));
    assert.ok(disclosure.includes("downloads.cursor.com"));
    assert.equal(await p.locator("#terms").isEnabled(), true);
    if (process.env.OPENBOT_SETUP_PREVIEW)
      await p.screenshot({ path: process.env.OPENBOT_SETUP_PREVIEW });
    await localFile(null);
    await p.locator("#local").waitFor();
    await localFile(__filename);
    await p.locator("#message").filter({ hasText: "size" }).waitFor();
    assert.ok(!fs.existsSync(path.join(profile, "workspace.sqlite")));
    console.log("✓ Fresh package, canceled picker and invalid local copy");
    if (!local && !download) return;
    await complete();
    const prompt = p.getByLabel("Prompt", { exact: true }).first();
    if (offline) {
      await p.context().setOffline(true);
      await prompt.fill("What is the capital of France? Answer in one word.");
      await prompt.press("Enter");
      await p
        .getByText(/\bParis\b/i)
        .first()
        .waitFor({ timeout: 90000 });
      console.log("✓ Fresh workspace answered using the bundled model");
    }
    await prompt.fill("Remember that I prefer short answers");
    await prompt.press("Enter");
    await p.getByText("I’ll remember that for this bot.").first().waitFor();
    console.log("✓ Genuine interface imported and local workspace created");
    await app.close();
    app = null;
    await start();
    await p
      .getByLabel("Prompt", { exact: true })
      .first()
      .waitFor({ timeout: 90000 });
    await p.getByText("I’ll remember that for this bot.").first().waitFor();
    console.log(
      "✓ Next launch verified the local cache and reopened chat without setup",
    );
    await app.close();
    app = null;
    const cache = path.join(
      profile,
      "Interfaces",
      target.platform + "-" + target.version,
    );
    fs.appendFileSync(
      path.join(cache, "index.html"),
      "\n<!-- test damaged copy -->",
    );
    await start();
    await p.locator("#message").filter({ hasText: "verified" }).waitFor();
    console.log("✓ Unexpected interface change rejected before loading");
    if (!download) {
      await complete();
      await p.getByText("I’ll remember that for this bot.").first().waitFor();
      console.log("✓ Reimport preserved the original conversation");
    }
  } catch (error) {
    if (p && !p.isClosed())
      console.error(
        (
          await p
            .locator("body")
            .innerText({ timeout: 3000 })
            .catch(() => "")
        ).slice(-400),
      );
    throw error;
  } finally {
    await app?.close();
    fs.rmSync(root, {
      recursive: true,
      force: true,
      maxRetries: 4,
      retryDelay: 200,
    });
  }
}
testSetup().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
