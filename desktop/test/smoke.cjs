"use strict";
// Exercise the signed package with a disposable home. No real provider key,
// personal chat data or vendor services are needed.
const { documentBytes, spreadsheetBytes } = require("../office/write.cjs");
const { _electron } = require("playwright-core");
const assert = require("node:assert/strict");
const { createServer } = require("node:http");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { setTimeout: wait } = require("node:timers/promises");
const build = path.resolve(__dirname, "../../build/desktop");
const installed = process.env.OPENBOT_TEST_INSTALLED === "1";
const executablePath = path.join(
  installed ? path.join(os.homedir(), "Applications") : build,
  "Open Bot.app/Contents/MacOS/Open Bot",
);
const requests = [];
const server = createServer(async (req, res) => {
  if (req.method === "GET" && req.url === "/v1/models") {
    res.writeHead(200, { "Content-Type": "application/json" });
    return res.end(JSON.stringify({ data: [{ id: "studio/model" }] }));
  }
  if (req.url !== "/v1/chat/completions" || req.method !== "POST") {
    res.writeHead(404);
    return res.end();
  }
  let input = "";
  for await (const chunk of req) input += chunk;
  const data = JSON.parse(input);
  requests.push(data);
  const ordinal = requests.length;
  const delta = (content) =>
    "data: " + JSON.stringify({ choices: [{ delta: { content } }] }) + "\n\n";
  res.writeHead(200, { "content-type": "text/event-stream" });
  if (data.messages.at(-1).content === "Stop this reply") {
    res.write(delta("Waiting for cancellation"));
    return;
  }
  res.write(delta("Studio response "));
  await wait(350);
  res.end(delta("number " + ordinal) + "data: [DONE]\n\n");
});

async function smoke() {
  assert.ok(
    fs.existsSync(executablePath),
    "Build the macOS app first with npm run desktop:build.",
  );
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), "open-bot-ui-"));
  const env = { ...process.env, HOME: temp, CFFIXED_USER_HOME: temp };
  const errors = [];
  const testWindow = (page) => {
    page.setDefaultTimeout(25000);
    page.on("pageerror", (e) => errors.push(e.message.slice(0, 180)));
  };
  let app, page;
  const label = (name) => page.locator('[aria-label="' + name + '"]').first();
  const exact = (text) => page.getByText(text, { exact: true }).first();
  const visible = async (text, timeout = 25000) =>
    page.locator("body").filter({ hasText: text }).waitFor({ timeout });
  const open = async () => {
    app = await _electron.launch({ executablePath, env, timeout: 100000 });
    const profile = await app.evaluate(({ app }) => app.getPath("userData"));
    assert.equal(
      fs.realpathSync(profile),
      path.join(
        fs.realpathSync(temp),
        "Library/Application Support/Open Bot Desktop",
      ),
    );
    assert.equal(await app.evaluate(({ app }) => app.isPackaged), true);
    page = await app.firstWindow({ timeout: 55000 });
    testWindow(page);
    await label("Prompt").waitFor({ timeout: 60000 });
    await label("Connect models").waitFor();
  };
  const models = async () => {
    const [panel] = await Promise.all([
      app.waitForEvent("window", { timeout: 45000 }),
      label("Connect models").click(),
    ]);
    testWindow(panel);
    await panel.locator("#new").waitFor();
    return panel;
  };
  const chat = async (text) => {
    await label("Prompt").fill(text);
    await label("Prompt").press("Enter");
  };
  const clickMenu = async (label) => {
    await app.evaluate(({ Menu }, label) => {
      const item = Menu.getApplicationMenu()
        .items.flatMap((i) => i.submenu?.items ?? [])
        .find((i) => i.label === label);
      if (!item) throw Error("Missing menu item " + label);
      item.click();
    }, label);
  };
  try {
    await new Promise((resolve, reject) =>
      server.once("error", reject).listen(0, "127.0.0.1", resolve),
    );
    await open();
    console.log("✓ Packaged chat launched in a temporary profile");
    const original = await app.evaluate(({ BrowserWindow, screen }) => {
      const win = BrowserWindow.getAllWindows()[0];
      const bounds = win.getBounds();
      const width = screen.getDisplayMatching(bounds).workArea.width;
      win.setSize(...win.getMinimumSize());
      return { bounds, width, min: win.getMinimumSize()[0] };
    });
    await page.waitForFunction((width) => innerWidth === width, original.min);
    await label("View conversation details").click();
    await page
      .locator(
        'button[aria-label="Back to details"],button[aria-label="Bot settings"]',
      )
      .first()
      .waitFor();
    if (original.width > original.min)
      await page.waitForFunction((width) => innerWidth > width, original.min);
    if (await label("Back to details").isVisible())
      await label("Back to details").click();
    await label("Private browser").waitFor();
    await label("Create a routine").waitFor();
    assert.doesNotMatch(
      await page.locator("body").innerText(),
      /Couldn't render this|unexpected error/,
    );
    await label("Close").click();
    await page.waitForFunction((width) => innerWidth === width, original.min);
    await app.evaluate(
      ({ BrowserWindow }, bounds) =>
        BrowserWindow.getAllWindows()[0].setBounds(bounds),
      original.bounds,
    );
    console.log(
      "✓ Bot details resize the window, expose local controls and restore its width",
    );
    const voice = async (mode) => {
      const [popup] = await Promise.all([
        app.waitForEvent("window", { timeout: 45000 }),
        label("Start voice " + mode).click(),
      ]);
      testWindow(popup);
      await popup.getByText("Start listening", { exact: true }).waitFor();
      return popup;
    };
    let dictation = await voice("input");
    await dictation.locator("textarea").fill("Review this draft");
    await dictation.getByText("Add to message").click();
    await label("Prompt").filter({ hasText: "Review this draft" }).waitFor();
    assert.equal(requests.length, 0);
    await label("Prompt").fill("");
    console.log("✓ Voice input returns a draft without transmitting it");
    if (process.env.OPENBOT_TEST_APPLE === "1") {
      await chat("Calculate six times seven. Reply with only the two digits.");
      await page
        .getByText(/^42[.!]?$/)
        .first()
        .waitFor({ timeout: 180000 });
      console.log("✓ Apple Intelligence returned the correct result");
    }
    let panel = await models();
    const manualConnection = async () => {
      await panel.locator("#manual:visible, #provider:visible").waitFor();
      if (await panel.locator("#manual").isVisible())
        await panel.locator("#manual").click();
    };
    await manualConnection();
    await panel.locator("#provider").selectOption("custom");
    await panel
      .locator("#base")
      .fill("http://127.0.0.1:" + server.address().port + "/v1");
    await panel.locator("#discover").click();
    await panel.locator("#choose").selectOption("studio/model");
    await panel.locator("#scope").selectOption("default");
    await panel.locator("#test").click();
    await panel.locator("#status").filter({ hasText: "Connected." }).waitFor();
    assert.equal(requests.length, 1);
    await panel.locator("#save").click();
    await panel
      .locator("#status")
      .filter({ hasText: "Workspace default saved." })
      .waitFor();
    await panel.getByText("Bot instructions", { exact: true }).click();
    await panel.locator("#workspace textarea").fill("Use short answers.");
    await panel.getByText("Save instructions").click();
    await panel.getByText("Saved for Open Bot.").waitFor();
    await panel.close();
    console.log(
      "✓ Model discovery, test request, workspace default and bot instructions",
    );
    await label("New Bot").click();
    await exact("Create").waitFor();
    await page.keyboard.type("Nova");
    await exact("Create").click();
    await label("Nova").waitFor();
    await label("View conversation details")
      .filter({ hasText: "Nova" })
      .waitFor();
    // Generate test input in memory. The fixture never leaves the temporary profile.
    const pdf = await app.evaluate(async ({ BrowserWindow }) => {
      const window = new BrowserWindow({
        show: false,
        webPreferences: {
          sandbox: true,
          contextIsolation: true,
          nodeIntegration: false,
        },
      });
      try {
        await window.webContents.loadURL(
          "data:text/html," +
            encodeURIComponent("<p>The project is called Otter.</p>"),
        );
        return (await window.webContents.printToPDF({})).toString("base64");
      } finally {
        window.destroy();
      }
    });
    // 1.16 opens the file picker directly. 1.15 has a composer menu.
    const direct = await label("Attach file").isVisible();
    if (!direct) await label("Composer actions").click();
    const [chooser] = await Promise.all([
      page.waitForEvent("filechooser"),
      (direct ? label("Attach file") : exact("Attach files")).click(),
    ]);
    await chooser.setFiles([
      {
        name: "memo.txt",
        mimeType: "text/plain",
        buffer: Buffer.from("The test color is cyan."),
      },
      {
        name: "brief.pdf",
        mimeType: "application/pdf",
        buffer: Buffer.from(pdf, "base64"),
      },
      {
        name: "outline.docx",
        mimeType:
          "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        buffer: await documentBytes("# Weekly brief\n\nReview draft three."),
      },
      {
        name: "totals.xlsx",
        mimeType:
          "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        buffer: await spreadsheetBytes("Item | Total\n---|---\nDesk | 15"),
      },
    ]);
    await exact("memo").waitFor();
    await exact("brief").waitFor();
    await exact("outline").waitFor();
    await exact("totals").waitFor();
    await chat("Read this test memo");
    await visible("Studio response number 2");
    assert.equal(requests.at(-1).model, "studio/model");
    assert.match(
      requests.at(-1).messages.at(-1).content,
      /memo\.txt\nThe test color is cyan/,
    );
    assert.match(
      requests.at(-1).messages.at(-1).content,
      /brief\.pdf\nThe project is called Otter/,
    );
    assert.match(
      requests.at(-1).messages.at(-1).content,
      /outline\.docx\nWeekly brief[\s\S]*Review draft three/,
    );
    assert.match(
      requests.at(-1).messages.at(-1).content,
      /totals\.xlsx\n\[Results\][\s\S]*B2 = 15/,
    );
    assert.doesNotMatch(JSON.stringify(requests.at(-1)), /%PDF-|JVBERi0|UEsDB/);
    await exact("memo").click();
    await visible("The test color is cyan.");
    await label("Back to chat").click();
    await exact("brief").click();
    await visible("The project is called Otter.");
    await label("Download file").waitFor();
    await label("Back to chat").click();
    console.log(
      "✓ Text, PDF and Office attachments reach the provider as extracted text",
    );
    const hoverReply = () =>
      page
        .getByText("Studio response number 2", { exact: true })
        .last()
        .hover();
    if (process.env.OPENBOT_TEST_VOICE === "1") {
      await app.evaluate(({ BrowserWindow }) => {
        BrowserWindow.getAllWindows()[0].webContents.setAudioMuted(true);
      });
      await page.evaluate(() => {
        const play = HTMLMediaElement.prototype.play;
        HTMLMediaElement.prototype.play = function () {
          HTMLMediaElement.prototype.play = play;
          this.addEventListener(
            "playing",
            () => {
              window.clipDuration = this.duration;
            },
            { once: true },
          );
          return play.call(this);
        };
      });
      await hoverReply();
      await label("More message actions").click();
      await exact("Read aloud").click();
      await page.waitForFunction(
        () => Number.isFinite(window.clipDuration) && window.clipDuration > 0,
      );
      assert.equal(requests.length, 2);
      console.log(
        "✓ The muted chat player plays a local speech clip without sending another prompt",
      );
    }
    await hoverReply();
    await label("Add reaction").click();
    await label("React with 👍").click();
    const reaction = () =>
      page.locator('button[aria-label*="Toggle your 👍 reaction"]');
    await reaction().waitFor();
    await label("Open account menu").click();
    await exact("Settings").click();
    await page
      .locator('.sand-settings-nav__item[aria-label="Models"]')
      .waitFor();
    const [privacy] = await Promise.all([
      app.waitForEvent("window", { timeout: 45000 }),
      page
        .locator('.sand-settings-nav__item[aria-label="Privacy & data"]')
        .click(),
    ]);
    testWindow(privacy);
    const savedFile = path.join(temp, "test-export.txt");
    // Route the file picker into the disposable home, leaving the real
    // user's Finder, recent files and Downloads folder alone.
    await app.evaluate(({ dialog }, filePath) => {
      global.restoreTestDialog = dialog.showSaveDialog;
      dialog.showSaveDialog = async () => ({ filePath, canceled: false });
    }, savedFile);
    try {
      await privacy.getByText("Export this chat…").click();
      await privacy.getByText(/Saved a text copy/).waitFor();
      const saved = fs.readFileSync(savedFile, "utf8");
      assert.match(saved, /memo\.txt/);
      assert.match(saved, /brief\.pdf/);
      assert.match(saved, /Read this test memo/);
      assert.doesNotMatch(
        saved,
        /The test color is cyan|The project is called Otter/,
      );
    } finally {
      await app.evaluate(({ dialog }) => {
        dialog.showSaveDialog = global.restoreTestDialog;
        delete global.restoreTestDialog;
      });
      await privacy.close();
    }
    await page.keyboard.press("Escape");
    console.log(
      "✓ Local settings export only the visible chat and attachment names",
    );
    await chat("Stop this reply");
    await visible("Waiting for cancellation");
    await clickMenu("Stop reply");
    await visible("Stopped.");
    await label("Search").click();
    await page.keyboard.type("Read this test memo");
    await page
      .getByText(/Read this test memo/)
      .last()
      .waitFor();
    await page.keyboard.press("Escape");
    await label("Nova").click({ button: "right" });
    await exact("Pin").click();
    const pinned = () =>
      page.locator('[data-layout="pinned"][aria-label="Nova"]');
    await pinned().waitFor();
    console.log("✓ Cancellation, message search and pinning");
    panel = await models();
    await panel.getByText("New group", { exact: true }).click();
    await panel.locator(".member input").first().check();
    await panel.locator(".member input").last().check();
    await panel.getByPlaceholder("Project team").fill("Team room");
    await panel.getByText("Create group").click();
    await label("View conversation details")
      .filter({ hasText: "Team room" })
      .waitFor();
    await chat("Take turns in the group");
    await visible("Studio response number 5");
    assert.equal(requests.length, 5);
    assert.match(requests[3].messages[0].content, /Use short answers/);
    assert.doesNotMatch(requests[4].messages[0].content, /Use short answers/);
    assert.match(
      requests[4].messages.at(-1).content,
      /Open Bot: Studio response number 4/,
    );
    assert.doesNotMatch(JSON.stringify(requests[3]), /cyan/);
    console.log(
      "✓ Two named group speakers, instructions and conversation isolation",
    );
    await label("Nova").click();
    await label("View conversation details")
      .filter({ hasText: "Nova" })
      .waitFor();
    await label("Prompt").fill("Unsent draft");
    await wait(1200);
    await app.close();
    app = null;
    await open();
    await pinned().waitFor();
    await pinned().click({ button: "right" });
    await exact("Unpin").click();
    await pinned().waitFor({ state: "detached" });
    await page.reload();
    await label("Nova").waitFor();
    await label("Nova").click({ button: "right" });
    await exact("Pin").waitFor();
    await page.keyboard.press("Escape");
    console.log("✓ Sidebar pins survive restart and unpinning survives reload");
    await label("Nova").click();
    await label("Prompt").filter({ hasText: "Unsent draft" }).waitFor();
    await reaction().waitFor();
    await reaction().click();
    await reaction().waitFor({ state: "detached" });
    await exact("memo").click();
    await visible("The test color is cyan.");
    await label("Back to chat").click();
    await label("Prompt").fill("");
    await hoverReply();
    await label("Reply to Nova message").click();
    await chat("After restart");
    await visible("Studio response number 6");
    assert.equal(requests.length, 6);
    assert.match(
      requests.at(-1).messages.at(-1).content,
      /Studio response number 2\n\nAfter restart/,
    );
    assert.doesNotMatch(JSON.stringify(requests.at(-1)), /👍/);
    console.log(
      "✓ Reactions survive a restart and the chosen quote reaches the model",
    );
    assert.ok(
      requests.at(-1).messages.some((m) => m.content?.includes("cyan")),
    );
    dictation = await voice("chat");
    await dictation
      .locator("#voices option")
      .nth(1)
      .waitFor({ state: "attached" });
    await dictation.locator("#voices").selectOption({ index: 1 });
    await dictation.getByLabel("Read replies aloud").uncheck();
    await dictation.locator("textarea").fill("A reviewed transcript");
    await dictation.getByText("Send", { exact: true }).click();
    await dictation
      .locator("#answer")
      .filter({ hasText: "Studio response number 7" })
      .waitFor();
    assert.equal(
      requests.at(-1).messages.at(-1).content,
      "A reviewed transcript",
    );
    await dictation.close();
    await visible("Studio response number 7");
    console.log(
      "✓ Reviewed voice text and reply appear in the original conversation",
    );
    const [browser] = await Promise.all([
      app.waitForEvent("window", { timeout: 45000 }),
      clickMenu("Private browser…"),
    ]);
    testWindow(browser);
    await browser.locator("#address").fill("http://127.0.0.1/");
    await browser.locator("#go").click();
    await browser
      .locator("#error")
      .filter({ hasText: "Only public web pages" })
      .waitFor();
    assert.equal(await browser.locator("#ask").isEnabled(), false);
    console.log("✓ The private browser blocks loopback navigation");
    if (process.env.OPENBOT_TEST_WEB === "1") {
      await browser
        .locator("#address")
        .fill("https://www.iana.org/help/example-domains");
      await browser.locator("#go").click();
      await browser.locator("#ask:enabled").waitFor({ timeout: 40000 });
      await browser.locator("#ask").click();
      await browser.locator("#review").waitFor();
      const original = await browser.locator("#excerpt").inputValue();
      assert.ok(
        original.trim().length > 30,
        "Expected visible text to review.",
      );
      await browser.locator("#cancel").click();
      assert.equal(requests.length, 7);
      await browser.locator("#ask").click();
      await browser.locator("#excerpt").fill("Reviewed text only");
      await browser.locator("#send").click();
      await visible("Studio response number 8");
      const last = requests.at(-1).messages.at(-1).content;
      assert.match(last, /Reviewed text only/);
      assert.match(last, /https:\/\/www\.iana\.org/);
      assert.ok(!last.includes(original.trim().slice(0, 30)));
      console.log(
        "✓ Public website loads, cancel sends nothing, only edited text reaches the provider",
      );
    }
    await browser.close();
    await label("Nova").click({ button: "right" });
    await exact("Delete").click();
    await page
      .getByRole("button", { name: "Delete", exact: true })
      .last()
      .click();
    await label("Nova").waitFor({ state: "detached" });
    console.log(
      "✓ Draft, history, model and attachment survive a restart, then bot deletion succeeds",
    );
    const model = process.env.OPENBOT_TEST_OLLAMA_MODEL;
    if (model) {
      const port = Number(process.env.OPENBOT_TEST_OLLAMA_PORT || 11434);
      assert.ok(
        Number.isInteger(port) && port > 0 && port <= 65535,
        "Invalid loopback port",
      );
      const base = "http://127.0.0.1:" + port;
      const { listModels, validate, generate } = require("../models.cjs");
      // Use an already installed local model. Tests never pull weights,
      // change server configuration, or submit any personal chat history.
      for (const protocol of ["ollama", "chat", "responses", "messages"]) {
        const c = validate({
          protocol,
          base: base + (protocol === "ollama" ? "" : "/v1"),
          model,
        });
        assert.ok(
          (await listModels(c)).includes(model),
          "Missing model for " + protocol,
        );
        const parts = [];
        const reply = await generate(c, {
          instructions: "Keep your answer short.",
          messages: [{ role: "user", content: "Name a color. Just one word." }],
          signal: AbortSignal.timeout(60000),
          onText: (part) => parts.push(part),
        });
        assert.ok(reply.trim());
        assert.equal(parts.at(-1), reply);
        console.log(
          "✓ Live Ollama model discovered and returned text via " + protocol,
        );
      }
      await label("New Bot").click();
      await exact("Create").waitFor();
      await page.keyboard.type("Local check");
      await exact("Create").click();
      await label("View conversation details")
        .filter({ hasText: "Local check" })
        .waitFor();
      const previous = requests.length;
      panel = await models();
      await panel.locator("#new").click();
      await manualConnection();
      await panel.locator("#provider").selectOption("ollama");
      await panel.locator("#base").fill(base);
      await panel.locator("#discover").click();
      await panel.locator("#choose").selectOption(model);
      await panel.locator("#scope").selectOption("bot");
      await panel.locator("#test").click();
      await panel
        .locator("#status")
        .filter({ hasText: "Connected." })
        .waitFor({ timeout: 50000 });
      await panel.locator("#save").click();
      await panel
        .locator("#status")
        .filter({ hasText: "Selected for Local check." })
        .waitFor();
      await panel.close();
      await chat("Say hello in one word.");
      await visible("Local check replied", 60000);
      const { DatabaseSync } = require("node:sqlite");
      const db = new DatabaseSync(
        path.join(
          temp,
          "Library/Application Support/Open Bot Desktop/workspace.sqlite",
        ),
        { readOnly: true },
      );
      try {
        const message = JSON.parse(
          db.prepare("SELECT body FROM entries ORDER BY seq DESC LIMIT 1").get()
            .body,
        );
        assert.equal(message.role, "assistant");
        assert.ok(
          message.content.trim() &&
            !message.interrupted &&
            !message.isStreaming,
        );
      } finally {
        db.close();
      }
      assert.equal(requests.length, previous);
      console.log(
        "✓ The packaged app selected a real local model and saved its reply",
      );
    }
    assert.deepEqual(errors, []);
  } catch (e) {
    if (page && !page.isClosed()) {
      console.error(
        "Last view:",
        (
          await page
            .locator("body")
            .innerText({ timeout: 2500 })
            .catch(() => "")
        ).slice(-500),
      );
      if (errors.length) console.error("Renderer errors:", errors);
    }
    throw e;
  } finally {
    try {
      await app?.close();
    } finally {
      server.closeAllConnections();
      server.close();
      fs.rmSync(temp, { recursive: true, force: true });
    }
  }
}
smoke().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
