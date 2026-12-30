<p align="center"><img src="assets/codex-bot.svg" alt="" width="82"></p>

<h1 align="center">Open Bot</h1>

<p align="center">
  <a href="https://github.com/Korrizits/Open-Bot/actions/workflows/ci.yml"><img alt="Continuous integration" src="https://img.shields.io/github/actions/workflow/status/Korrizits/Open-Bot/ci.yml?branch=main&style=flat-square&label=tests"></a>
  <a href="https://github.com/Korrizits/Open-Bot/releases"><img alt="Latest release" src="https://img.shields.io/github/v/release/Korrizits/Open-Bot?style=flat-square"></a>
  <a href="LICENSE"><img alt="MIT source license" src="https://img.shields.io/badge/source-MIT-2f855a?style=flat-square"></a>
</p>

Work with a team of bots on Mac, Windows or iPhone. Give each bot a role and a model. Bots can ask one another for help and bring the answer back to your conversation.

[**Open Bot 0.10.3 for Windows, Mac and iPhone**](https://github.com/Korrizits/Open-Bot/releases/tag/v0.10.3) · [SHA256SUMS.txt](https://github.com/Korrizits/Open-Bot/releases/download/v0.10.3/SHA256SUMS.txt) · [Signature](https://github.com/Korrizits/Open-Bot/releases/download/v0.10.3/SHA256SUMS.txt.sig) · [Changes](CHANGELOG.md) · [Privacy](PRIVACY.md) · [Security](SECURITY.md)

| Platform | Package | First launch |
| --- | --- | --- |
| Mac · Apple Silicon · macOS 26+ | [Download DMG](https://github.com/Korrizits/Open-Bot/releases/download/v0.10.3/Open-Bot-0.10.3-macOS-arm64.dmg) | Drag Open Bot to Applications. Use Apple Intelligence or connect a model. |
| Windows 10/11 · x64 | [Download Setup EXE](https://github.com/Korrizits/Open-Bot/releases/download/v0.10.3/Open-Bot-0.10.3-Windows-x64-Setup.exe) | Install for your account. Use the included Qwen model or connect a provider. |
| iPhone · iOS 26+ | [Unsigned device IPA](https://github.com/Korrizits/Open-Bot/releases/download/v0.10.3/Open-Bot-0.10.3-iPhone-unsigned.ipa) | [Sign the app and its components](ios/README.md#get-it-onto-a-phone), then choose **Use on device**. |

**Updates.** If automatic updates are already enabled, quit after the download finishes to install 0.10.3. On Windows and Mac, enable **Automatic updates on quit** in the Open Bot menu. The app verifies the signed checksum list and downloads the matching installer. On iPhone, enable **Check automatically** in Settings for release notices. Sign each new IPA with the same account and app identifier before installing over your existing app. These checks are optional.

**Desktop setup.** Choose **Get started** for a verified download of the [Grok Bot desktop interface](https://grok.com/bot/download) or select an existing copy. The installer contains Open Bot and its runtime. The interface stays with you. Open Bot verifies the files before use. Only import software you are entitled to use.

**Connect an account.** Open **Models**, choose **Connect model** and sign in through your browser. Choose a model and select **Save model**. Open Bot includes CLIProxyAPI for ChatGPT, Claude, Google Antigravity, Kimi and Grok. Access depends on your provider and plan. You can also use an API key or local server.

**Signing** matters for these community builds. The Mac app has an ad hoc signature and is unnotarized. The Windows installer is unsigned. The operating system may warn about or block these downloads. Check the hashes before use or [build from source](desktop/README.md#building-from-source). The iPhone IPA requires Apple signing and provisioning before installation.

## On your phone

Choose **Use on device** to chat with no server, computer, proxy or account. On a [compatible iPhone](https://support.apple.com/en-us/121115), Open Bot uses the downloaded Apple Intelligence model when ready. The app also includes Qwen 2.5 0.5B for offline replies when Apple’s model is unavailable or doesn’t start within 20 seconds. Tap the bot’s name and choose **Model → Qwen 2.5** to use it exclusively. You can also download Qwen 2.5 1.5B once in **Settings → Models** for a larger offline model. Each choice keeps inference on your phone.

Create a second bot named Robin. Ask your first bot to **“Ask Robin to read https://example.org and explain the page.”** Open the browser, let Robin browse and follow the handoff in either chat. Both bots can use local models. The website still needs internet access.

To work on a document together, attach it and type **“@Robin find the due date.”** Open the excerpt in either chat to see what was shared. The original stays with the first bot.

Hold a message to reply in a thread or turn a bot answer into a voice memo. Ask a bot to compare two links, read a PDF, or open the browser to keep a page for offline reading. Compare tabs without reloading, save addresses for later or draft text for a blank field on a website. You choose what goes into the field.

Share a photo, PDF, link or selection from another iPhone app. Choose a local bot and it can answer when you reopen Open Bot. You can also let selected bots use the same signed-in browser for a task. Apple Home and direct sharing depend on your signing capabilities.

Use **+** to attach a photo, open a file or choose an iPhone tool. Dictate a message, start voice chat or follow a reply from the Dynamic Island on supported devices. Save answers as editable pages. A routine can remind you or run on the phone while the app is open. [See the iPhone guide](ios/README.md).

## In a conversation

| Try this | What happens |
| --- | --- |
| “Remember that I prefer metric units.” | Saves a memory for this bot. Ask “What do you remember?” to review it. |
| “Save a skill called Brief: List the decision and next steps.” | Creates reusable instructions. Say “Use Brief” with your notes. |
| Mention `@Nova` in a group | Addresses one bot. Mention `@everyone` to include the whole team. |
| “Stop now” | Stops the reply. Sending a new instruction can redirect work in progress. |
| “Open example.org/guide and expand Visitor hours” on iPhone | Try this with a real page and section name. The bot opens a matching disclosure and quotes that section. |
| “What’s the total Fee on example.org/prices?” on iPhone | Use your own table URL and column name. The phone can calculate a total with a citation. |
| “Search www.python.org for asyncio” on iPhone | Opens the browser with a proposed site search. Let the bot read the results or take over. |
| “Book a 30-min intro with Jordan next week. Prefer mornings.” on iPhone | Finds openings locally. Pick a time, then check and save the event in the system editor. |
| “Draft an email to paul@example.org about Friday” on iPhone | Opens an editable draft in chat. You decide whether to send it in Mail. |
| “Ask Nova to review this draft” on desktop | Shows the handoff for approval. Nova receives the task and any explicit quote. |
| “Compare https://www.iana.org/ and https://example.com/” on desktop | Opens each page for review before the selected model receives the excerpts. |
| “Every weekday at 9 AM, plan my day” on desktop | Opens a routine draft with its time, prompt and recipients. |
| `/save report.pdf` on desktop | Lets you save a completed reply locally. Word, Markdown, plain text and Excel tables are also supported. |

## Model choice

On iPhone, **Settings → Models** offers ChatGPT sign-in, OpenRouter authorization and 40 provider presets. The app embeds CLIProxyAPI request translation and talks directly to the selected provider. Hosted inference needs internet access and appropriate credentials. Leave a bot on **On device** for local inference. To run your own compact model offline, [import a compatible GGUF file](ios/README.md#import-your-own-model) and choose the bot that should use it.

Custom connections support Chat Completions, Responses, Anthropic Messages and Ollama, plus Gemini on iPhone. Use an exact model ID or request a list from the endpoint. An external CLIProxyAPI instance is optional. `127.0.0.1` always refers to the device running Open Bot. A proxy can forward requests off-device.

**Each device has its own workspace.** The desktop app uses the verified interface with an independent local coordinator. The iPhone client uses native SwiftUI. The hosted Grok account, cloud computer, team sync, phone calls and provider-specific tools are outside this edition. Model capabilities, responses and fees vary.

- [Desktop setup, model formats, file limits and testing](desktop/README.md)
- [iPhone setup, signing, local tools and optional connections](ios/README.md)
- [Contributing](CONTRIBUTING.md) · [Notices](NOTICE.md) · [License](LICENSE) · [Build checks](https://github.com/Korrizits/Open-Bot/actions/workflows/ci.yml)

Open Bot is an independent community project. No vendor affiliation or endorsement is implied.

## Earlier Windows edition

The original Windows workflow uses Grok Bot 0.24.0, a supervised worker and separate provider sign-ins. Its source, local profile and setup remain separate from the 0.10.3 desktop app. The 0.10.3 installer leaves that installation and its data alone.

<details>
<summary>Windows 0.1.11 features, provider setup, security disclosures and build commands</summary>

## Windows workspace in 0.1.11

<p align="center"><img src="docs/assets/readme-hero.svg" alt="Illustration of the earlier Windows workspace with a private browser" width="840"></p>

Open Bot turns a model connection into coworkers that remember their role, keep their own conversations, collaborate in group chats, and return to scheduled work. Each coworker can use an isolated browser while you watch, approve consequential actions, or take over directly.

- **Coworkers coordinate while work is running.** They can ask each other for current context, hand off focused work, and bring the answer back to the active task.
- **Model choice stays yours.** Set workspace defaults, then override model, reasoning, and Fast mode for an individual coworker.
- **Computer use is visible.** Every coworker gets a private local browser profile with a live view and a full-window takeover surface.
- **Recurring work survives the chat.** Routines run through a supervised current-user worker while your Windows session remains signed in.
- **Connected apps stay intentional and local.** The genuine Grok Bot sidebar entry becomes **Connected apps**, where your installation connects directly to your own Composio project. Open Bot operates no shared plugin backend.

## Bring the provider you already use

**Supported providers:** OpenAI Codex, Claude, Google, Kimi, xAI, OpenRouter, and local models.

Open Bot supports reviewed CLIProxyAPI sign-in routes, direct OpenAI and OpenRouter API keys, Vertex AI service-account import, and loopback servers such as Ollama, LM Studio, or vLLM through OpenAI-compatible streaming chat completions and tool calling. OpenRouter starts with Ox Alpha selected. Capability depends on the model and server; that independently installed server may itself download models, contact a remote backend, or retain data.

[Compare provider setup, models, and limitations →](docs/PROVIDERS.md)

## What you can do

| Work                  | Open Bot behavior                                                                                                          |
| --------------------- | -------------------------------------------------------------------------------------------------------------------------- |
| **Direct chat**       | Give one coworker a durable role, model, reasoning level, and private conversation.                                        |
| **Team chat**         | Add coworkers to a shared room where they can coordinate, message each other, and report one useful result.                |
| **Search & Research** | Require public-web evidence and source-backed answers instead of invented citations.                                       |
| **Computer use**      | Watch a 30 FPS private browser stream, approve actions in chat, enable scoped Always allow, or take control.               |
| **Routines**          | Schedule recurring work through the local Always On worker.                                                                |
| **Image generation**  | Use GPT Image 2 when a direct OpenAI API key is connected.                                                                 |
| **Connected apps**    | Search services through Composio; reads are bounded, writes require a direct request, and destructive actions are blocked. |

## Legacy Windows setup

1. These instructions apply to existing copies of the 0.1.11 installer. For new installations use the [combined release](https://github.com/Korrizits/Open-Bot/releases/latest). The older worker remains in the [0.1.11 source](https://github.com/Korrizits/Open-Bot/tree/v0.1.11).
2. Let Setup reuse a verified Grok Bot 0.24.0 installation, or explicitly authorize the separate vendor-hosted download.
3. Launch Open Bot and choose a provider. Authentication opens only reviewed official pages; Open Bot never asks for the provider password.
4. Create a coworker, choose its model, and give it a real job.

For silent deployment, upgrade behavior, or a clean uninstall, use the [installation guide](docs/INSTALLATION.md).

## Local by default, explicit when it is not

```mermaid
flowchart LR
  You["You"] --> App["Open Bot desktop"]
  App -->|"authenticated loopback"| Bridge["Local bridge"]
  Bridge --> Models["Your selected model provider"]
  Bridge --> Browser["Per-coworker private browser"]
  Bridge -. "separate sign-in + consent" .-> Cloud["Experimental vendor computer"]
  Bridge --> State["Current-user protected state"]
```

Private browser seats remain the default. Their ordinary page HTTP(S) and WebSocket traffic goes through an authenticated, fail-closed local proxy that blocks loopback, private, link-local, multicast, and metadata destinations. Profiles are isolated per coworker.

The experimental vendor computer is a separate shared account and machine. It requires its own sign-in and acknowledgement, may involve provider billing or telemetry, and never silently replaces Private mode. The selected AI provider remains the local chat and planning model in either computer mode.

Experimental vendor mode uses one persistent account box shared by every coworker. Zero vendor inference, telemetry, or charges cannot be guaranteed. Billing is possible. Credentials are protected with current-user Windows DPAPI. Logout requests verified remote deletion, but third-party retention remains governed by that provider.

[Read the architecture →](docs/ARCHITECTURE.md) &nbsp;·&nbsp; [Review security boundaries →](SECURITY.md) &nbsp;·&nbsp; [See what leaves the PC →](PRIVACY.md)

<details>
<summary><strong>Vendor dependency and release boundary</strong></summary>

When dependency download is authorized, Setup fetches the exact pinned file from `downloads.cursor.com` and verifies its size, version, Authenticode identity, and SHA-256:

```text
CA83A45EE489371D18D919B17FA49C547F9E9229B8CB0A2406B8E708D59DFF7D
```

Silent bootstrap requires `/BOOTSTRAPGROKBOT=1`. The separate Grok Bot installation remains installed if Open Bot Setup is canceled, fails, or Open Bot is later removed. Review the vendor's terms of service before opting in.

</details>

## Documentation

- [Installation](docs/INSTALLATION.md) — setup, silent install, upgrades, and uninstall behavior
- [Providers](docs/PROVIDERS.md) — authentication, model catalogs, local endpoints, and limitations
- [Connected apps](docs/CONNECTED-APPS.md) — Composio setup, OAuth lifecycle, action limits, and data flow
- [Architecture](docs/ARCHITECTURE.md) — components, request paths, trust boundaries, and local state
- [Troubleshooting](docs/TROUBLESHOOTING.md) — provider, model, browser, installer, and routine failures
- [Sources](docs/SOURCES.md) — upstream documentation, dependency pins, and provenance
- [Security](SECURITY.md) and [Privacy](PRIVACY.md) — controls, disclosures, and reporting
- [Contributing](CONTRIBUTING.md) — development workflow and review checklist

## Build the Windows installer from source

```powershell
npm ci
npm run check
npm test
npm run audit:release
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\build-installer.ps1
```

Canonical builds require a clean worktree, the exact supported vendor tree, reviewed dependency pins, and passing release audits. Development installers are marked **DO NOT PUBLISH** and cannot be promoted into release artifacts.

Open Bot supports Windows 10/11 x64 and pins Grok Bot 0.24.0 by exact source hash. Upstream drift fails closed. Open Bot source is available under the [MIT License](LICENSE); third-party and compatibility notices are listed in [NOTICE.md](NOTICE.md).

</details>
