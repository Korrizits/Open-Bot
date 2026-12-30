"use strict";
const { _electron } = require("playwright-core");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { createServer } = require("node:http");
const { setTimeout: wait } = require("node:timers/promises");
const assert = require("node:assert/strict");
const { Store } = require("../store.cjs");
const fixture = path.resolve(
  __dirname,
  "../../assets/provider-icons/anthropic-claude.png",
);
const requests = [];
let images = 0;
const server = createServer(async (req, res) => {
  let body = "";
  for await (const chunk of req) body += chunk;
  const data = JSON.parse(body);
  if (req.url === "/v1/images/generations") {
    images++;
    res.writeHead(200, { "content-type": "application/json" });
    return res.end(
      JSON.stringify({
        data: [{ b64_json: fs.readFileSync(fixture).toString("base64") }],
      }),
    );
  }
  requests.push(data.messages);
  const delta = (content) =>
    "data: " + JSON.stringify({ choices: [{ delta: { content } }] }) + "\n\n";
  res.writeHead(200, { "content-type": "text/event-stream" });
  if (data.messages.at(-1).content.startsWith("Hold ")) {
    res.write(delta("In progress " + requests.length));
    return;
  }
  res.end(delta("Completed request " + requests.length) + "data: [DONE]\n\n");
});
async function behavior() {
  const windows = process.platform === "win32";
  if (
    windows &&
    (!process.env.OPENBOT_TEST_EXECUTABLE || !process.env.OPENBOT_TEST_SOURCE)
  )
    throw Error(
      "Set OPENBOT_TEST_EXECUTABLE and OPENBOT_TEST_SOURCE to a packaged app and matching installer.",
    );
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "openbot-behavior-"));
  const profile = path.join(
    root,
    windows
      ? "Open Bot Desktop"
      : "Library/Application Support/Open Bot Desktop",
  );
  const executablePath =
    process.env.OPENBOT_TEST_EXECUTABLE ||
    path.resolve(
      __dirname,
      "../../build/desktop/Open Bot.app/Contents/MacOS/Open Bot",
    );
  const dbfile = path.join(profile, "workspace.sqlite");
  const env = {
    ...process.env,
    HOME: root,
    CFFIXED_USER_HOME: root,
    ...(windows
      ? { APPDATA: root, LOCALAPPDATA: root, USERPROFILE: root }
      : {}),
  };
  delete env.ELECTRON_RUN_AS_NODE;
  fs.mkdirSync(profile, { recursive: true });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  const before = new Store(dbfile);
  const first = before.get("selected");
  const second = before.create({ name: "Nova" }).id;
  before.create({ name: "Team", memberIds: [first, second] }, true);
  before.choose(
    null,
    before.saveModel({
      name: "Behavior fixture",
      base: "http://127.0.0.1:" + server.address().port + "/v1",
      model: "test",
      protocol: "chat",
      imageModel: "test-image",
    }),
  );
  before.close();
  const errors = [];
  let app, p;
  const q = (label) =>
    p.locator('[aria-label="' + label + '"]:visible').first();
  const t = (value) => p.getByText(value, { exact: true }).first();
  const chat = async (text) => {
    await q("Prompt").fill(text);
    await q("Prompt").press("Enter");
  };
  const visible = async (text) =>
    p.locator("body").filter({ hasText: text }).waitFor();
  const check = (page) => {
    page.setDefaultTimeout(20000);
    page.on("pageerror", (e) => errors.push(e.message.slice(0, 200)));
  };
  const open = async () => {
    app = await _electron.launch({
      executablePath,
      env,
      args: windows ? ["--user-data-dir=" + profile] : [],
      timeout: 110000,
    });
    p = await app.firstWindow({ timeout: 55000 });
    check(p);
    assert.equal(
      fs.realpathSync(await app.evaluate(({ app }) => app.getPath("userData"))),
      fs.realpathSync(profile),
    );
    await q("Prompt").waitFor({ timeout: 65000 });
  };
  try {
    if (windows) {
      const { windows: target } = require("../compatibility.cjs");
      const base = path.join(profile, "Interfaces");
      fs.mkdirSync(base);
      await require("../setup/import.cjs").prepareCache({
        target,
        cache: path.join(base, target.platform + "-" + target.version),
        source: path.resolve(process.env.OPENBOT_TEST_SOURCE),
        signal: AbortSignal.timeout(90000),
        asar: require("@electron/asar"),
      });
    }
    await open();
    await q("Open Bot").click();
    await chat("Hold this");
    await visible("In progress 1");
    await chat("Switch to a faster answer");
    await visible("Completed request 2");
    assert.doesNotMatch(JSON.stringify(requests[1]), /In progress 1/);
    await chat("Hold that");
    await visible("In progress 3");
    await chat("Stop now");
    await t("Stopped.").last().waitFor();
    await chat("Remember that my report should use metric units.");
    await visible("I’ll remember that for this bot.");
    await chat(
      "Save a skill called Checklist: Suggest an owner for every step",
    );
    await visible("Saved “Checklist”");
    assert.equal(requests.length, 3);
    await chat("Use Checklist to review this plan.");
    await visible("Completed request 4");
    assert.match(requests.at(-1)[0].content, /metric units/);
    assert.match(requests.at(-1)[0].content, /Suggest an owner/);
    assert.doesNotMatch(
      JSON.stringify(requests.at(-1).slice(1)),
      /Stop now|Suggest an owner/,
    );
    console.log("✓ Redirection, stop, local commands and per-turn skills");
    const [panel] = await Promise.all([
      app.waitForEvent("window"),
      q("Connect models").click(),
    ]);
    check(panel);
    await panel.getByText("Memory & skills", { exact: true }).click();
    await panel.getByText("my report should use metric units.").waitFor();
    await panel.getByText("New skill", { exact: true }).click();
    await panel.locator("#workspace input").fill("Summary");
    await panel.locator("#workspace textarea").fill("Write a concise summary.");
    await panel.getByText("Save skill", { exact: true }).click();
    await panel.getByText("Summary", { exact: true }).waitFor();
    await panel.close();
    await q("Team").click();
    await q("View conversation details").filter({ hasText: "Team" }).waitFor();
    await q("Prompt").pressSequentially("@");
    await p.getByText("everyone", { exact: true }).first().waitFor();
    await q("Prompt").pressSequentially("Nova");
    await wait(250);
    await q("Prompt").press("Enter");
    await q("Prompt").pressSequentially("review");
    await q("Prompt").press("Enter");
    await visible("Completed request 5");
    await wait(650);
    assert.equal(requests.length, 5);
    assert.match(requests.at(-1)[0].content, /You are Nova/);
    await chat("@everyone check in");
    await visible("Completed request 7");
    assert.doesNotMatch(JSON.stringify(requests.slice(-2)), /metric units/);
    console.log(
      "✓ Settings editor, native @ picker, @everyone and group isolation",
    );
    await q("Open Bot").click();
    await q("View conversation details")
      .filter({ hasText: "Open Bot" })
      .click();
    await p
      .locator(
        '[aria-label="Edit Bot avatar"]:visible,[aria-label="Bot settings"]:visible',
      )
      .first()
      .waitFor();
    if (!(await q("Edit Bot avatar").isVisible()))
      await q("Bot settings").click();
    await q("Edit Bot avatar").click();
    await t("Upload").click();
    await app.evaluate(({ dialog }, file) => {
      dialog.showOpenDialog = async () => ({
        canceled: false,
        filePaths: [file],
      });
      dialog.showMessageBox = async () => ({ response: 1 });
    }, fixture);
    await t("Browse files").click();
    await t("Set avatar").click();
    await t("Set avatar").waitFor({ state: "hidden" });
    await wait(500);
    const probe = new Store(dbfile);
    try {
      assert.ok(probe.avatar(first).dataUrl?.startsWith("data:image/png;"));
    } finally {
      probe.close();
    }
    await q("Edit Bot avatar").click();
    await t("Generate").click();
    const desc = p.locator("textarea:visible,input:visible").last();
    await desc.fill("A sunny garden");
    await p.getByText("Generate", { exact: true }).last().click();
    await t("Set avatar").waitFor({ timeout: 18000 });
    assert.equal(images, 1);
    await t("Set avatar").click();
    await t("Set avatar").waitFor({ state: "hidden" });
    console.log("✓ File picker, crop, saved avatar and approved generation");
    await app.close();
    app = null;
    await open();
    await q("Open Bot").click();
    await chat("What do you remember about me?");
    await visible("Here’s what I remember");
    await chat("Forget memory 1");
    await visible("I removed that memory.");
    await chat("Use Summary for my week");
    await visible("Completed request 8");
    assert.match(requests.at(-1)[0].content, /concise summary/);
    assert.doesNotMatch(
      JSON.stringify(requests.at(-1)),
      /metric units|owner for every/,
    );
    if (process.env.OPENBOT_TEST_WEB === "1") {
      const [browser] = await Promise.all([
        app.waitForEvent("window", { timeout: 55000 }),
        chat("Search the web for a botanical garden"),
      ]);
      check(browser);
      const website = browser.locator("#url");
      await website
        .filter({ hasText: /duckduckgo\.com/ })
        .waitFor({ timeout: 40000 });
      await browser.locator("#decline").click();
      await visible("Browser request canceled.");
      assert.equal(requests.length, 8);
      await chat("Compare https://www.iana.org/ and https://example.com/");
      await website.filter({ hasText: /www\.iana\.org/ }).waitFor();
      for (const [i, source] of ["IANA", "Example Domain"].entries()) {
        await browser.locator("#approve").click();
        await browser.locator("#excerpt").waitFor({ timeout: 60000 });
        const excerpt = await browser.locator("#excerpt").inputValue();
        assert.ok(excerpt.length > 20, "Empty excerpt " + source);
        assert.equal(requests.length, 8);
        await browser
          .locator("#excerpt")
          .fill("Reviewed public source " + (i + 1));
        await browser.locator("#prompt").fill("Compare in one sentence");
        await browser.locator("#send").click();
        if (!i) await website.filter({ hasText: /example\.com/ }).waitFor();
      }
      await visible("Completed request 9");
      const approved = requests.at(-1).at(-1).content;
      assert.match(
        approved,
        /Reviewed public source 1[\s\S]+Reviewed public source 2/,
      );
      assert.doesNotMatch(approved, /Internet Assigned Numbers|Example Domain/);
      await chat("Read https://www.iana.org/");
      await browser.locator("#approve").waitFor();
      await browser.close();
      await visible("Browser request canceled.");
      assert.equal(requests.length, 9);
      console.log(
        "✓ Public sites from chat, search consent, multi-page review, safe close and one grounded request",
      );
    }
    const handed = requests.length + 1;
    await app.evaluate(({ dialog }) => {
      dialog.showMessageBox = async () => ({ response: 1 });
    });
    await chat("Ask Nova to review this draft");
    await visible("Completed request " + handed);
    assert.equal(requests.length, handed);
    assert.match(requests.at(-1)[0].content, /You are Nova/);
    assert.deepEqual(requests.at(-1).slice(1), [
      { role: "user", content: "review this draft" },
    ]);
    await p
      .getByRole("button", { name: /^Nova(?:, Unread activity)?$/ })
      .first()
      .click();
    await q("View conversation details").filter({ hasText: "Nova" }).waitFor();
    await visible("review this draft");
    await visible("Completed request " + handed);
    const [draft] = await Promise.all([
      app.waitForEvent("window"),
      chat("Every weekday at 9:15 am, plan my day"),
    ]);
    check(draft);
    assert.equal(
      await draft.locator("#workspace textarea").inputValue(),
      "plan my day",
    );
    assert.equal(
      await draft.locator("#workspace input[type=time]").inputValue(),
      "09:15",
    );
    assert.equal(await draft.locator("#workspace select").inputValue(), "1-5");
    await draft.close();
    await chat("/routines");
    await visible("No routines yet");
    assert.equal(requests.length, handed);
    console.log(
      "✓ Approved handoff, both conversations and a routine draft without scheduling",
    );
    const profileAction = async (label) => {
      const [editor] = await Promise.all([
        app.waitForEvent("window"),
        q("Connect models").click(),
      ]);
      check(editor);
      await editor.locator('[data-page="bot"]').click();
      await Promise.all([
        editor.waitForEvent("close"),
        editor.getByText(label, { exact: true }).click(),
      ]);
    };
    await profileAction("Duplicate Bot…");
    await q("View conversation details")
      .filter({ hasText: "Nova copy" })
      .waitFor();
    await chat("Only in the duplicate");
    await visible("Completed request " + (handed + 1));
    assert.equal(requests.at(-1).length, 2);
    await profileAction("Reset conversation…");
    await q("Prompt").waitFor();
    await q("Nova copy").click();
    await q("View conversation details")
      .filter({ hasText: "Nova copy" })
      .waitFor();
    await chat("First turn after reset");
    await visible("Completed request " + (handed + 2));
    assert.doesNotMatch(
      JSON.stringify(requests.at(-1)),
      /Only in the duplicate/,
    );
    console.log("✓ Duplicate and reset with separate transcripts");
    const [savePanel] = await Promise.all([
      app.waitForEvent("window"),
      chat("/save Brief.pdf"),
    ]);
    check(savePanel);
    const saveFile = async (format) => {
      const output = path.join(root, "Brief." + format);
      await app.evaluate(({ dialog }, filePath) => {
        dialog.showSaveDialog = async () => ({ filePath, canceled: false });
      }, output);
      const options = savePanel.locator("#workspace select").last();
      if (format === "pdf") assert.equal(await options.inputValue(), "pdf");
      else await options.selectOption(format);
      await savePanel.getByText("Save reply…", { exact: true }).click();
      await savePanel
        .getByText("Reply saved.", { exact: true })
        .waitFor({ timeout: 58000 });
      return fs.readFileSync(output);
    };
    await savePanel
      .getByText("Files & replies", { exact: true })
      .last()
      .waitFor();
    assert.equal(
      await savePanel.locator("#workspace input").inputValue(),
      "Brief",
    );
    const pdf = await saveFile("pdf");
    assert.equal(pdf.toString("ascii", 0, 5), "%PDF-");
    const { execFileSync } = require("node:child_process");
    const parsed = windows
      ? await pdfText(pdf)
      : JSON.parse(
          execFileSync(
            path.resolve(executablePath, "../../Resources/PDFText"),
            [],
            { input: pdf },
          ),
        );
    const line = "Completed request " + (handed + 2);
    assert.ok(parsed.text.includes(line));
    const word = await saveFile("docx");
    assert.equal(
      await require("../office/read.cjs").extract("Brief.docx", word),
      line,
    );
    await savePanel.close();
    assert.equal(requests.length, handed + 2);
    console.log(
      "✓ Local PDF and Word exports round trip the selected reply without a model call",
    );
    await chat("/image an orchard at dawn");
    await visible("Image created.");
    assert.equal(images, 2);
    assert.equal(requests.length, handed + 2);
    const [imagesPanel] = await Promise.all([
      app.waitForEvent("window"),
      chat("/save"),
    ]);
    check(imagesPanel);
    await imagesPanel
      .getByText(/^Image-[0-9a-f]{8}\.png$/)
      .first()
      .waitFor();
    const savedImage = path.join(root, "result.png");
    await app.evaluate(({ dialog }, filePath) => {
      dialog.showSaveDialog = async () => ({ canceled: false, filePath });
    }, savedImage);
    await imagesPanel
      .getByText("Save a copy…", { exact: true })
      .first()
      .click();
    await imagesPanel.getByText("File saved.", { exact: true }).waitFor();
    assert.deepEqual(fs.readFileSync(savedImage), fs.readFileSync(fixture));
    await imagesPanel.close();
    console.log("✓ Approved image generation and original file download");
    assert.deepEqual(errors, []);
    console.log("✓ Restart, memory correction and durable skills");
  } catch (e) {
    if (p && !p.isClosed()) {
      for (const w of app.windows().filter((w) => w !== p && !w.isClosed())) {
        console.error(
          "Panel view:",
          (
            await w
              .locator("body")
              .innerText({ timeout: 2000 })
              .catch(() => "")
          ).slice(-450),
        );
      }
      console.error(
        "Last view:",
        (
          await p
            .locator("body")
            .innerText({ timeout: 2000 })
            .catch(() => "")
        ).slice(-660),
      );
      console.error(
        "Controls:",
        await p
          .locator("button:visible")
          .evaluateAll((nodes) =>
            nodes.slice(-15).map((x) => x.ariaLabel || x.innerText),
          )
          .catch(() => []),
      );
      if (process.env.OPENBOT_TEST_SCREENSHOT)
        await p
          .screenshot({ path: process.env.OPENBOT_TEST_SCREENSHOT })
          .catch(() => {});
    }
    throw e;
  } finally {
    await app?.close();
    server.closeAllConnections();
    server.close();
    fs.rmSync(root, { recursive: true, force: true, maxRetries: 8 });
  }
}
async function pdfText(bytes) {
  const { getDocument } = await import("pdfjs-dist/legacy/build/pdf.mjs");
  const task = getDocument({
    data: new Uint8Array(bytes),
    useSystemFonts: true,
  });
  try {
    const document = await task.promise;
    const page = await document.getPage(1);
    return {
      text: (await page.getTextContent()).items
        .map((item) => item.str)
        .join(""),
    };
  } finally {
    await task.destroy();
  }
}
behavior().catch((error) => {
  console.error(error);
  process.exitCode = 1;
  server.close();
});
