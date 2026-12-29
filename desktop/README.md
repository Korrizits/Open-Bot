# Open Bot for Mac

A standalone Apple Silicon app with a local chat workspace and the Grok Bot 1.16.0 desktop interface. Builds from a signed 1.15.1 installation also work. It opens without a vendor account, a terminal, a separate server or a cloud API key. You can use the model built into your Mac, connect a local server, or bring a hosted provider.

**Private build.** Build from an installation you are entitled to use. The generated application contains vendor interface files. Keep it and the contents of `build/` on your Mac. This repository contains the independent shell, adapters and preparation code. Follow the vendor's terms for your copy. This is an independent project.

## Build and install

You need Apple Silicon, macOS 26 or later, Xcode or Command Line Tools with the macOS 26 SDK or newer, Node.js 24 or newer and permission to use the [Grok Bot desktop interface](https://grok.com/bot/download). Apple Intelligence is optional when using another provider.

Run from the repository root.

```sh
npm ci
npm --prefix desktop ci
npm run desktop:check
npm run desktop:build
npm run desktop:smoke
npm run desktop:install
open "$HOME/Applications/Open Bot.app"
```

The default source is `/Applications/Grok Bot.app`. Set `GROK_BOT_APP` to the full path of another copy if necessary. Preparation checks the vendor code signature, team identifier, bundle identifier and exact archive hash listed in [prepare.cjs](prepare.cjs). It fails on interface changes. The source installation remains untouched. Review updated IPC contracts and rerun the package tests before accepting a new version.

**Optional vendor download.** To use 1.16.0 without replacing an existing installation, substitute `npm run desktop:build:vendor` for the build command. This explicitly requests the [pinned Apple Silicon image](https://downloads.cursor.com/grokbot/stable/darwin-arm64/1.16.0/Grok_Bot_1.16.0.dmg) from the vendor. [The download helper](vendor.cjs) checks the image size and SHA-256 before mounting it read-only, checks the app as above, then ejects the image and removes its temporary files. The vendor app is never launched. The normal build has no vendor download step.

The builder compiles the Swift helpers, copies the reviewed local interface into an independent Electron application, includes license notices and verifies the ad hoc signature. The output is `build/desktop/Open Bot.app`. The installed copy runs independently of the source checkout and the original app. It is a personal build without Developer ID notarization or automatic updates.

To update, quit Open Bot, rebuild and test, then run `npm run desktop:install -- --replace`. Installation stages the new bundle in your Applications directory and verifies it before swapping. Your profile is separate. To uninstall, quit and move `~/Applications/Open Bot.app` to Trash. Your workspace remains until you remove its profile.

## First conversation

1. Open **Open Bot** and type in the composer. Return sends and Shift–Return adds a line. The default Apple Intelligence model works locally when enabled in macOS System Settings.
2. Select **Connect models** or use **Open Bot → Models**. Choose a provider or custom endpoint, enter credentials if needed and choose **Fetch models**. You can also enter an exact model ID when discovery is unavailable.
3. **Test connection** sends a short request and may incur a provider charge. Choose the current bot, workspace default, or save without selecting. **Save model** keeps the connection for later.
4. Use the model button at the top of the chat to switch providers. Choose **Use workspace default** to clear a bot-specific override. The stop button and ⌘. cancel a live turn.

### Supported APIs

| Adapter | Base URL examples | Behavior |
| --- | --- | --- |
| Apple Intelligence | Built into macOS | Short text conversations with no API key. If the service cannot load the model before the first token, Open Bot retries once. |
| Chat Completions | `https://api.x.ai/v1`, `https://openrouter.ai/api/v1` | OpenAI-compatible chat and optional image input |
| Responses | `https://api.openai.com/v1` | Responses API with storage disabled in the request |
| Anthropic Messages | `https://api.anthropic.com/v1` | Messages API with the provider's API key header |
| Ollama | `http://127.0.0.1:11434` | Native [model discovery](https://docs.ollama.com/api/tags), [chat](https://docs.ollama.com/api/chat) and [image input](https://docs.ollama.com/capabilities/vision) |
| Local OpenAI-compatible server | `http://127.0.0.1:1234/v1`, `http://127.0.0.1:11434/v1` | LM Studio, Ollama in compatibility mode or a service you run |

Presets also cover Google Gemini, Kimi and DeepSeek. Choose **Custom endpoint** to enter your own base URL and API format. HTTPS is required outside loopback. Put keys in the API key field. Embedded credentials, query strings, fragments and provider redirects are refused. If a server only supports full responses, turn off **Stream replies**. Enable **Send images** only for a model with image input.

If you remove a connection, Open Bot cancels any pending reply that still needs it, including queued group speakers. Affected bots switch to Apple Intelligence. Removing a connection cannot recall a request a provider already received. Review the workspace default and individual overrides before sending another message. Open Bot never retries a request with a different provider.

## Work with bots

| Task | Where to find it |
| --- | --- |
| Create a bot | The sidebar plus button or ⌘N |
| Save a role or style | **Open Bot → Bot instructions** |
| Compare different models | Assign each bot its model and choose **File → New group**. Members answer in order. |
| Search, pin or delete | Search in the sidebar. Secondary-click a bot for its menu. |
| Reply to a message or add an emoji | Hover over a message and choose the reply arrow or smile. A reply includes up to 2,000 characters of the selected message for context. Reactions stay local. |
| Listen to a message | Hover over a reply, open **More message actions** and choose **Read aloud**. The system voice generates audio in memory on this Mac. |
| Receive a completion alert | Open the conversation details, choose **Bot settings** and turn on **Notifications**. Allow notifications for Open Bot in macOS if prompted. |
| Attach a file | Choose **Attach file** in the composer, or use the plus menu in 1.15.1. Select the sent card to preview or save a copy. |
| Dictate or use spoken replies | The composer microphone or voice button. Choose **Start listening** to request permission, then review the transcript. Voice chat also remembers the system voice you pick for the bot. |
| Read a public page | **File → Private browser** or ⇧⌘B. Select text and choose **Ask bot** to review it. |
| Schedule a prompt | **Open Bot → Routines**. Choose daily, weekdays or one weekday. Pause, resume, edit, delete or run manually. |
| Appearance | Open the sidebar account menu and choose **Settings**. |
| Check recipients or export the current chat | **Open Bot → Privacy & data**. Choose **Show local files** to locate the profile in Finder. |

A routine runs in the Mac's local time while the app is open and the computer is awake. Closing the main window hides it. Quit with ⌘Q to stop the app. Missed time slots are skipped. Scheduled requests include recent conversation history and may incur model charges. Changing the model, API endpoint, image permission or group membership pauses the schedule before its next run. Review the recipients in **Routines** before choosing **Resume**.

The native controls share the local chat history. The Mac implementation does not connect to Grok's hosted account, cloud computers, live calls, mobile sync, hosted skills or enterprise integrations. The browser is user-controlled. A bot can reason about reviewed excerpts and cannot operate the Mac. Voice uses local speech services and the selected text model. Model capabilities, limits and answer quality depend on the selected service.

## Your data

- The local profile is `~/Library/Application Support/Open Bot Desktop`. Its SQLite database stores bots, model settings, drafts, routine definitions and conversation history. The files directory contains attachments. These are ordinary local files. Protect them as you would other private documents.
- **Export this chat** creates a separate plain text copy of the current conversation with speaker names, UTC timestamps, visible messages and attachment names. Attached files, unsent drafts, credentials and internal model context are excluded. A message itself may quote sensitive information. Protect the exported file separately, even if you delete the original chat.
- Completion alerts are optional per bot. They only appear outside the focused conversation, and include no chat content, bot names or provider names.
- API keys are encrypted with Electron safeStorage and macOS Keychain protection. The chat renderer receives only the selected model label and activity state for the switcher. Editing the endpoint or API format requires a new key or explicit removal of the saved key.
- A selected model receives its instructions, recent conversation context and submitted files. Changing providers can send earlier history to the new provider. A group sends its shared chat and earlier responses to each participating model. A locally running server may itself relay data elsewhere.
- Attach up to ten files per prompt, 16 MiB combined. UTF-8 text files support up to 300,000 bytes each. PNG, JPEG and WebP images are limited to 8 MiB each. Images are only sent on the originating turn.
- Searchable PDFs support up to 150 pages, 8 MiB and 300,000 bytes of extracted text per file. macOS PDFKit extracts copyable text locally. The original is kept for preview and download. The model receives the file name and extracted text, which can include hidden text. Text from attachments can reappear in later context. For scanned pages and charts, attach an image to a compatible vision model.
- A private browser opens an in-memory session for a bot. Public web traffic goes through an authenticated loopback proxy. Downloads and device permissions are disabled. Closing the browser clears that session. The page origin and reviewed text are included in the chat when you choose **Send to chat**. Remove any private content before sending.
- Speech input requires a supported on-device language and macOS permission. The helper does not store audio. Typing remains available when speech recognition is unavailable. Disable **Read replies aloud** for private surroundings.

## Testing

```sh
npm run check
npm test
npm run desktop:check
npm run desktop:test
npm run audit:release
npm audit
npm --prefix desktop audit
```

The root test suite includes the portable desktop tests. Native Windows integration tests require Windows. The desktop check validates JavaScript and formatting, and type-checks Swift on macOS. For interactive development, run `npm run desktop:prepare` followed by `npm run desktop:start`.

After building, run `npm run desktop:smoke` to exercise the packaged executable across two launches using a disposable profile and a loopback model fixture. It does not require an API key, access the microphone or play audio. Optional live checks are explicit.

```sh
OPENBOT_TEST_APPLE=1 OPENBOT_TEST_WEB=1 OPENBOT_TEST_VOICE=1 npm run desktop:smoke
```

The Apple check sends a simple arithmetic prompt to the local model. The web check opens the public IANA example-domains page, cancels a preview, then sends edited test text to the loopback fixture. The voice check verifies playback of a local speech clip in a muted test window. No check uses a paid provider, changes system sound settings or requests microphone access.

Set `OPENBOT_TEST_INSTALLED=1` to exercise the app in `~/Applications` with a fresh temporary profile. To also check all four server API formats, start an Ollama server that supports each format and specify the exact name of a model already installed locally. Use a model that runs on the Mac. This option submits synthetic test prompts to the server and checks model selection in the packaged app. The test never starts Ollama or downloads a model.

```sh
OPENBOT_TEST_INSTALLED=1 OPENBOT_TEST_OLLAMA_PORT=11434 \
  OPENBOT_TEST_OLLAMA_MODEL='smollm2:135m-instruct-q4_K_M' npm run desktop:smoke
```
