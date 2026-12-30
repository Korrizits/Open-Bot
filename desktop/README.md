# Open Bot Desktop

[Download Open Bot](https://github.com/Korrizits/Open-Bot/releases/latest) for Apple Silicon on macOS 26+ or Windows 10/11 x64. The [iPhone client](../ios/README.md) works independently.

## Install and launch

1. Download the package and `SHA256SUMS.txt` from the same release. Compare the digest using `shasum -a 256 <file>` on Mac or `Get-FileHash -Algorithm SHA256 <file>` in PowerShell. Check the source and publisher before opening software. The Mac build uses ad hoc signing without notarization and Windows Setup has no Authenticode signature. Your system may block either package.
2. **Mac** users can drag Open Bot from the disk image to Applications. **Windows** users can run Setup as their ordinary account. This installs `%LOCALAPPDATA%\Programs\Open Bot Desktop` and creates shortcuts. The old 0.1.11 Windows app and profile remain separate.
3. On the first launch, choose **Get started** to request the reviewed [desktop interface](https://grok.com/bot/download) from the vendor. Alternatively, use **Use an existing copy** with a matching Mac app or disk image, or the matching Windows installer or application archive. Use only a copy you are entitled to use.
4. Open Bot checks the approved version, archive and interface digests in [compatibility.cjs](compatibility.cjs). It uses the Mac app signature or the pinned Windows installer payload to verify the source. It never launches the vendor installer. On later launches it verifies the cached interface before loading. If verification fails, select a verified source again. Reimporting keeps your conversations.

Once configured, the shell and model connections work without the source checkout, an Open Bot account, a companion application or a hosted Open Bot service. Network models and websites require connectivity.

**Automatic updates.** Enable **Open Bot → Automatic updates on quit** in the installed desktop app. On Windows press Alt to show the application menu. The app checks GitHub when enabled, on launch and every 24 hours while running. It downloads a newer stable installer, verifies the release signature and package checksum, and installs after you quit. Wait for installation to finish before reopening. Closing a Mac window leaves the app running. Use Quit to apply an update.

**Manual updates.** Use **Check for updates → Install on quit** for a single upgrade. Automatic installation requires the standard per-user Windows installation or a writable Open Bot.app in /Applications or ~/Applications on Apple Silicon. If installation fails or the menu is disabled, use the [combined release](https://github.com/Korrizits/Open-Bot/releases/latest). Versions through 0.9.0 need a one-time manual upgrade to receive the updater. The separately imported interface is managed independently.

**Removal.** Move the Mac app to Trash or use Installed apps on Windows to uninstall. Your local workspace remains in the location described below.

## First conversation

1. Open **Open Bot** and type in the composer. Return sends and Shift–Return adds a line. On Mac, the default Apple Intelligence model runs locally when enabled and available. New Windows workspaces use bundled Qwen 2.5 0.5B for offline text. Upgrading preserves existing model choices. Select Qwen in Models to use it in an existing workspace. Press Alt to show the Windows menu bar.
2. For a hosted account, open **Models**, then **Connect model**. Choose ChatGPT, Claude, Google Antigravity, Kimi or Grok. Finish signing in through your browser, then choose a returned model and **Save model**. Open Bot starts the bundled CLIProxyAPI helper automatically. Access depends on your account and provider. For other services choose **Use an API key or local server**.
3. **Test connection** sends a short request and may incur a provider charge. Choose the current bot, workspace default, or save without selecting. **Save model** keeps the connection for later.
4. Use the model button at the top of the chat to switch providers. Choose **Use workspace default** to clear a bot-specific override. The stop button and ⌘. or Ctrl+. cancel a live turn.

### Manual connections

| Adapter | Base URL examples | Behavior |
| --- | --- | --- |
| Qwen 2.5 0.5B | Bundled with the Windows offline package | Local text generation using a CPU helper. Long requests and images require a different model. |
| Apple Intelligence | Built into macOS | Short text conversations with no API key. If the service cannot load the model before the first token, Open Bot retries once. |
| Chat Completions | `https://api.x.ai/v1`, `https://openrouter.ai/api/v1` | OpenAI-compatible chat and optional image input |
| Responses | `https://api.openai.com/v1` | Responses API with storage disabled in the request |
| Anthropic Messages | `https://api.anthropic.com/v1` | Messages API with the provider's API key header |
| Native Gemini | `https://generativelanguage.googleapis.com/v1beta` | Google API key, streaming text and optional image input |
| Ollama | `http://127.0.0.1:11434` | Native [model discovery](https://docs.ollama.com/api/tags), [chat](https://docs.ollama.com/api/chat) and [image input](https://docs.ollama.com/capabilities/vision) |
| Local OpenAI-compatible server | `http://127.0.0.1:1234/v1`, `http://127.0.0.1:11434/v1` | LM Studio, Ollama in compatibility mode or a service you run |
| CLIProxyAPI | `http://127.0.0.1:8317/v1` | Optional Chat Completions preset for an existing proxy |

The desktop picker includes all 40 iPhone provider presets, plus local and compatibility options. For regional services, enter the requested region, resource or account identifier. Check the resulting endpoint before entering a key. Public catalogs omit your key. Enter a model ID manually when discovery is unavailable. Presets configure API access and do not sign in to subscription accounts or guarantee access to a model. Choose **Custom endpoint** to enter your own base URL and API format. HTTPS is required outside loopback. Put keys in the API key field. Embedded credentials, query strings, fragments and provider redirects are refused. If a server only supports full responses, turn off **Stream replies**. Enable **Send images** only for a model with image input.

Removing a model interrupts pending work that needs that connection. Affected selections fall back to Apple Intelligence on Mac or require a new model on Windows. An existing request cannot be recalled. Check the recipients in **Privacy & data** before changing the model on a populated conversation.

## Working with bots

| Task | How |
| --- | --- |
| Create a bot | Use the sidebar plus button or ⌘N / Ctrl+N. Give it a role in **Bot instructions**. |
| Customize a bot | Open the conversation details and choose **Bot settings**. Upload and crop a photo, or configure an image generation model and approve a generation request. |
| Remember a preference | Say “Remember that I prefer metric units”. Ask “What do you remember?” or say “Forget memory 1”. Review, edit or remove saved notes under **Memory & skills**. Group access is off by default. |
| Teach a skill | Say “Save a skill called Brief: List the decision and next steps”. Say “Use Brief” with your material. Skills are named instructions. Enable them for other bots in **Memory & skills**. |
| Copy or reset | Choose **Duplicate Bot** to copy a role, enabled skills, voice, avatar and model. Copied routines start paused. A fresh copy has no chat, files or personal memory. **Reset conversation** removes chat text and keeps that bot’s settings, files, memories, skills and routines. |
| Work together | Create a group of two to six bots with **File → New group**. Mention one member with @, reply to that member, or include everyone. Responses arrive in sequence. A later speaker sees earlier replies. |
| Delegate a task | In a direct chat, try “Ask Nova to review this outline”. Review the named recipient, model, task and optional quotation before approving. If Nova is busy, the task waits without interrupting the current reply. Stop in the sending chat to cancel the wait. The reply appears in both chats. |
| Change course | Send a follow-up to redirect an active reply. Say “Stop now”, use the stop control or press ⌘. / Ctrl+. |
| Find work | Search from the sidebar. Use the context menu to pin, hide or delete a bot. Hover over a message to reply or react. Quoted text is limited to 2,000 characters. |
| Generate an image | With an image model configured, type `/image` followed by a description. Confirm the recipient and description. The image model must return base64 PNG, JPEG or WebP data. The result stays with the chat files. |
| Save results | Choose **File → Files & replies**, press ⇧⌘S / Ctrl+Shift+S or type `/save Brief.pdf`. Pick a completed model reply. Text and Markdown keep the source. Word and PDF format headings and bold text. Excel exports the first Markdown table as text in up to 26 columns. |
| Use your voice | Choose the microphone or voice chat control, then **Start listening**. Review the transcript before sending. Select a system voice or choose **Read aloud** on an existing reply. |
| Review the web | Type “Read https://www.iana.org/”, “Search the web for hiking trails” or “Compare” with up to four public URLs. Review the pages and edit the excerpts. **File → Private browser** also lets you navigate and select text yourself. |
| Schedule work | Try “Every weekday at 9 AM, plan my day”. Review the prompt, time and recipients before saving. **Routines** lets you edit, pause, resume, delete or run manually. Type `/routines` to list them. |
| Get notified | Turn on **Notifications** in Bot settings and allow system notifications. Alerts omit bot names and message contents. |
| Get help | Send `/help` for examples. This command stays local. |

Desktop routines follow local time while Open Bot is open and the computer is awake. Closing the Mac window hides it. Quit with ⌘Q. Closing the main Windows window quits the app. Missed time slots are skipped. Scheduled requests include recent conversation history and may incur charges. A model, endpoint, image permission or group membership change pauses the schedule before its next run. Review the recipients before choosing **Resume**.

The desktop coordinator handles chat and local actions. It has no hosted Grok account, remote computer, mobile sync, Slack, Teams, calling or purchasing service. The private browser is user-controlled. A model can read approved excerpts. It has no general access to the computer.

## Your data

- **Local files.** The profile is `~/Library/Application Support/Open Bot Desktop` on Mac or `%APPDATA%\Open Bot Desktop` on Windows. **Privacy & data → Show local files** reveals it. The SQLite database and attachments are ordinary user files. Protect your profile. API keys use Electron safeStorage and the OS credential service.
- **What is sent.** The current provider receives applicable instructions, saved memories, skills, recent history and submitted file content. Switching providers can send earlier messages to the new provider. Group messages are shared with each participating model. A loopback service may relay requests elsewhere. Explicit memory-management commands and canceled browser requests stay out of automatic model history.
- **Attachments.** Attach up to 20 files per message, 16 MiB combined and 8 MiB each. UTF-8 text and extracted document text are limited to 300,000 bytes per file. Searchable PDFs support up to 150 pages. DOCX import reads document paragraphs, XLSX import reads visible cell values, and PPTX import reads slide text. PDFs and Office files can contain text you cannot see on screen. Review sensitive documents before submitting. The original document stays in your profile. Text can reappear in later prompts. Images in PNG, JPEG or WebP format are sent only on the originating turn to a compatible model. The model may have a smaller context window.
- **Exports.** Save a reply, download an original file, or use **Privacy & data → Export this chat** for visible text, names, UTC timestamps and attachment names. Exports stay wherever you save them, even if you later delete the chat.
- **Browser.** An authenticated loopback proxy limits browsing to public sites. Downloads and device permissions are disabled. Only approved excerpts and source information go to the model. Temporary sessions clear on close. Choose **Temporary then Save future sessions** to start a blank, persistent session for this chat. Saved cookies and site storage can keep you signed in across restarts. Choose **Saved then Clear and switch** or delete the chat to remove that site data. Clearing site data keeps earlier messages.
- **Voice.** Speech requires a supported local language and microphone permission. The app uses the operating system’s local speech engine. Typed input remains available when recognition is unavailable.

## Building from source

Use Node.js 24+ and the checked-in lockfiles. The root package also supports the separate historical Windows build. The version for the standalone apps comes from [desktop/package.json](package.json).

```sh
npm ci
npm --prefix desktop ci
npm run desktop:check
npm test
npm run audit:release
npm run desktop:check:vendor
```

**Public builds** contain the independent runtime, setup and app code. Only files in the package allowlist may enter the app archive. The renderer is imported on the user’s device. Publish packages only from `build/release/` after verifying the contents, signatures and hashes. Keep the rest of `build/` private.

| Target | Dependencies | Build command |
| --- | --- | --- |
| macOS arm64 | Apple Silicon, macOS 26 SDK or newer with Swift and the system image tools | `npm run desktop:release:mac` |
| Windows x64 | .NET SDK with .NET Framework 4.8 reference assemblies, NSIS 3, tar and a network connection to fetch the pinned Electron zip | `npm run desktop:release:win -- --offline` |

On Windows, place `makensis` on the path or set `MAKENSIS` to its full path. The same packaging script can cross-build the x64 installer on Mac with a native NSIS compiler. The Windows runtime includes a local speech helper and PDF.js reader.

**Private Mac builds** can include your verified local interface. `npm run desktop:build` reads `/Applications/Grok Bot.app` by default. Set `GROK_BOT_APP` to select a different signed and reviewed copy of 1.16.1, 1.16.0 or 1.15.1. Alternatively `npm run desktop:build:vendor` downloads the pinned 1.16.1 disk image, checks it and mounts it read-only during preparation. The original app remains untouched. Keep the resulting application private.

```sh
npm run desktop:build
npm run desktop:smoke
npm run desktop:behavior
npm run desktop:install
open "$HOME/Applications/Open Bot.app"
```

To replace a previous private build, quit it first and use `npm run desktop:install -- --replace`. The installer stages the new bundle and verifies its signature before a swap.

## Testing

```sh
npm run check
npm test
npm run desktop:check
npm run desktop:test
node desktop/test/browser-session.cjs
node desktop/test/models-settings.cjs
npm run audit:release
npm audit
npm --prefix desktop audit
```

The root test suite includes the portable desktop tests. Windows CI compiles the voice helper and opens the packaged first-run screen in an isolated profile. Run `npm run desktop:smoke:pdf` after installing desktop dependencies to test the isolated PDF.js reader. Native Windows integration tests require Windows. The desktop check validates JavaScript and formatting, and type-checks Swift on macOS. For interactive development, run `npm run desktop:prepare` followed by `npm run desktop:start`.

After building a private Mac app, run `npm run desktop:smoke` to exercise the packaged executable across two launches using a disposable profile and a loopback model fixture. It does not require an API key, access the microphone or play audio. Optional live checks are explicit.

```sh
OPENBOT_TEST_APPLE=1 OPENBOT_TEST_WEB=1 OPENBOT_TEST_VOICE=1 npm run desktop:smoke
```

The Apple check sends a simple arithmetic prompt to the local model. The web check opens the public IANA example-domains page, cancels a preview, then sends edited test text to the loopback fixture. The voice check verifies playback of a local speech clip in a muted test window. No check uses a paid provider, changes system sound settings or requests microphone access.

Set `OPENBOT_TEST_INSTALLED=1` to exercise the app in `~/Applications` with a fresh temporary profile. To also check all four server API formats, start an Ollama server that supports each format and specify the exact name of a model already installed locally. Use a model that runs on the Mac. This option submits synthetic test prompts to the server and checks model selection in the packaged app. The test never starts Ollama or downloads a model.

```sh
OPENBOT_TEST_INSTALLED=1 OPENBOT_TEST_OLLAMA_PORT=11434 \
  OPENBOT_TEST_OLLAMA_MODEL='smollm2:135m-instruct-q4_K_M' npm run desktop:smoke
```

Run `OPENBOT_TEST_WEB=1 npm run desktop:behavior` for the packaged group, public web, memory, avatar, handoff, scheduling, duplication, reset and file-export flows. Tests use temporary profiles and synthetic requests.

After a public Mac build, `npm run desktop:smoke:setup` verifies first launch and invalid file handling. Set `OPENBOT_TEST_SOURCE` to a local approved disk image for import, cache validation, tamper detection and recovery. Setting `OPENBOT_TEST_DOWNLOAD=1` explicitly tests a live download from the vendor.

### Packaged Windows behavior checks

Set `OPENBOT_TEST_EXECUTABLE` to the absolute path of the packaged `Open Bot.exe` and `OPENBOT_TEST_SOURCE` to a matching, authorized Windows vendor installer or application archive. Run `npm run desktop:smoke:setup` to exercise import, restart, cache rejection and recovery. Run `npm run desktop:behavior` to test the workspace against a loopback model fixture. Both commands use disposable profiles. Set `OPENBOT_TEST_WEB=1` for the optional live public-site comparison. If the host exports `ELECTRON_RUN_AS_NODE`, remove it from the test shell before launching Electron.

For a Windows offline build, set `OPENBOT_TEST_WIN_OFFLINE=1` when running the setup check with a local installer. The test also asks a fresh workspace a question with the renderer offline. Run `node desktop/test/offline-smoke.cjs <extracted-resources/Offline>` to test the helper directly, including cancellation and recovery.

## Release verification

Verify each desktop installer on its host with `node desktop/verify-release.cjs --desktop`. Use the official 7-Zip executable on Windows via `SEVENZIP`. Some compatible tools add synthetic archive files. Stage the two verified installers and the verified iPhone package together and publish a single SHA256SUMS.txt under the shared version tag.

Follow the [combined release procedure](../scripts/RELEASE.md) to check the receipts and prepare one download folder after native verification.

### Verify the complete release on a Mac

Prepare the public Mac and Windows packages from the same checkout. Build the unsigned phone package using `ios/Scripts/package.sh`, then copy it into `build/release/` as `Open-Bot-<version>-iPhone-unsigned.ipa`. Keep that directory dedicated to public packages.

On the packaging Mac, run `npm run release:verify` with 7-Zip’s `7zz` on the path or set the `SEVENZIP` environment variable to its absolute path. This verifies the Mac disk image and signature, compares the Windows installer contents with its build inventory, checks the iPhone app and widget, and writes `SHA256SUMS.txt`. It refuses unexpected files. Re-run the check after rebuilding any target.
