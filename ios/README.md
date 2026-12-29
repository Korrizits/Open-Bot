# Open Bot for iPhone

Open Bot is a native SwiftUI app for iOS 26 and newer. It has its own workspace, icon and controls. The chat layout and workflows take cues from the [Grok Bot iPhone app](https://apps.apple.com/us/app/grok-bot/id6794501026) and [mobile guide](https://docs.grok.com/grok-bot/mobile). It runs independently of the desktop app.

**Choose Use on device.** A fresh install can answer in airplane mode. No Open Bot account, application server, proxy or computer is required to chat. Open the bot’s profile to change its model.

| On-device choice | Behavior |
| --- | --- |
| **On device** (default) | Uses Apple Intelligence when ready. If the model is disabled, unsupported, missing its assets or silent for the first 20 seconds, the built-in Qwen model can answer locally. A refusal or a partially generated response never triggers a switch. |
| **Apple Intelligence** | Uses only Apple’s [on-device Foundation Models framework](https://developer.apple.com/documentation/foundationmodels) on a [supported iPhone](https://support.apple.com/en-us/121115) with the system model enabled and downloaded. |
| **Qwen 2.5** | Uses only the included [Qwen2.5-0.5B-Instruct](https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF) Q4_K_M weights and [llama.cpp](https://github.com/ggml-org/llama.cpp/releases/tag/b13791) in the app. The weights take about 491 MB. No additional model download is required. |

Qwen works best with short requests. It can make mistakes. This build reserves 512 of its 4,096 context tokens for the answer, drops older history when needed and asks for a shorter message if the current input cannot fit. It does not load arbitrary models from attachments. You can use the local tools, notes, files, search and routines without invoking either language model. See [model and runtime licenses](OpenBot/ModelLicenses.txt).

## Get it onto a phone

The GitHub release includes an **unsigned device IPA**. A stock iPhone requires an Apple signature and provisioning for both the app and its embedded Live Activity extension. The embedded model framework must be signed too. An unsigned IPA cannot be installed by opening it in Files.

### Install a release

Download the iPhone IPA and `SHA256SUMS.txt` from the same [GitHub release](https://github.com/Korrizits/Open-Bot/releases). Compare the IPA's checksum with the value in that file before signing. On a Mac you can run `shasum -a 256 Open-Bot-0.3.0-iPhone-unsigned.ipa`.

If you use [Sideloadly](https://sideloadly.io/), select the paired iPhone, load the IPA and use Apple ID signing. Keep the embedded extension enabled so Live Activities and Dynamic Island work. Leave file sharing off to keep the workspace private. A paired phone with Wi-Fi sync enabled can install over the local network. Unlock it if prompted. With a free Apple account the signature lasts seven days, so refresh the same app with the same account before it expires.

On first launch, tap **Use on device**. For a quick offline check, select **Qwen 2.5** under the bot's name, save, disconnect from the network and ask a short question. The weights are included in the app.

### Build from source with Xcode

Use a Mac with Xcode 26 or later. Run these commands at the repository root. The first command downloads and verifies the weights and runtime into the ignored build directory. The app requires no runtime connection to GitHub or Hugging Face.

```sh
ios/Scripts/prepare-model.sh
open ios/OpenBot.xcodeproj
```

1. Select the OpenBot scheme.
2. Add your Apple Account in Xcode Settings. Under Signing & Capabilities select your team for both OpenBot and OpenBotActivity. Leave automatic signing enabled.
3. If Xcode requests a unique identifier, set the project’s `OPENBOT_BUNDLE_ID` build setting to your own reverse-DNS identifier for Debug and Release. The widget ID inherits it with an `.activity` suffix.
4. Choose your paired iPhone, enable Developer Mode when prompted, and run with ⌘R. Apple documents [running on devices](https://developer.apple.com/documentation/xcode/running-your-app-in-simulator-or-on-a-device) and [signed distribution](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases).

No signing material is checked in. For an independently signed export, archive the OpenBot scheme in Xcode and export using a distribution method available to your team. Keep the Live Activity extension and llama framework embedded and signed.

If both targets already have working local signing profiles, you can use the archive script from the repository root. Supply your Apple Team ID and your own bundle identifier. A third argument can point to an existing Xcode export options plist for a local signed IPA.

```sh
ios/Scripts/archive.sh "$TEAM_ID" "$BUNDLE_ID"
ios/Scripts/archive.sh "$TEAM_ID" "$BUNDLE_ID" /path/to/ExportOptions.plist
```

This script leaves private archives under `build/ios-work/personal`, separate from the public unsigned release. It does not register devices or ask Apple to issue certificates. Export eligibility depends on the provisioning and distribution method available to your Apple team.

## In the app

- Tap the name at the top of a chat to edit a bot’s name, shape, color, role and model. Duplicate a role without copying chat, learned memory or files. Copied routines start paused.
- Use **+** on the Bots screen to create bots or a group of two to six. Long-press a conversation to pin, hide, duplicate or mark it unread. Search covers messages, bots, groups, files and routines.
- In groups, type `@` to choose one or more members. Replying to a bot addresses it. An ordinary message or `@everyone` includes all members in sequence. Earlier replies appear in later members’ context.
- Send a follow-up to redirect a reply. Tap stop or send “Stop now” to end it. Long-press a message to react, select text, quote, copy, share, or hear it read aloud.
- Tap the document card under a long reply or use **Save as Text** on any message to export just that text to Files. Website cards are derived from the URL on your phone. They fetch no thumbnails or page contents. Review the URL before opening it.
- Try “Remember that Friday is free”, “What do you remember?” and “Forget Friday”. Personal memories stay out of group instructions. Resetting a chat preserves its profile, memory, files and routines.
- Try “Save a skill called Brief: List the decision and next steps.” Mention Brief in a message to load that skill’s instructions. Skills do not execute code.
- Use **+ → Offline tools** for local summary excerpts, possible action items, word counts and notes. Commands work on typed text, quoted messages or attached excerpts. `/help` lists them. `/note` and `/notes` save and list notes within the current conversation.
- In Files or another app that offers **Open in**, choose **Open Bot** for a supported photo, PDF or text file. Pick a conversation to add a copy to its unsent draft. Cloud file providers may download the original on demand.
- Add photos, camera images, UTF-8 text or readable PDFs with **+**. Tap a file to review the extracted text. Each message accepts four files, up to 12 MB each. Vision reads image text and suggests labels locally. Each excerpt is capped at 4,000 characters. Apple Intelligence can require a shorter total prompt.
- In an individual chat, **+ → This iPhone** can add selected contacts, today’s events and open reminders to a draft. Try “Show my calendar today” or “Remind me to pack water”. Confirm the suggestion to use iPhone tools. Calendar edits, reminder creation and Mail drafts require user action. System apps can sync changes to the accounts configured on your phone.
- Routines are reusable prompts with optional local notification reminders. Try “Every weekday at 8am, plan my morning”. Choose **Set up a routine** to edit the prompt and enable reminders. Open a reminder to review and send the prompt. There is no remote scheduler, hosted browser, shared cloud computer, cloud account sync or unattended execution after iOS suspends the app.
- Dictation requires a supported on-device speech language and microphone permission. Voice chat uses an individual bot with its on-device model. Dictation, voice and ongoing replies can show Live Activities on the Lock Screen and supported Dynamic Islands. They expose progress and elapsed time. Tap to open the current chat. Expand for Cancel, End, Stop or Send. Send requires authentication, local processing, a nonempty transcription and an empty draft.
- Voice chat pauses when you leave the app. Dictation normally stops for review. With **Settings → Continue dictation in background** enabled and a Live Activity active, a dictation you start can continue for up to 56 seconds total. You can cancel from the Live Activity. iOS controls [background audio](https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/playandrecord) and widget presentation.
- Shortcuts include List Bots, Send Message, Start Dictation and Start Voice Chat. The primary bot is the default. Send Message opens a draft for review if a destination is external, work is ongoing or the chat already has a draft. Siri itself follows your Apple settings.

## Messaging another bot

In a private chat, type **@** and choose a bot, tap **+ → Message another bot**, or try “Have Robin review my outline”. Long-press a completed question or answer and choose **Ask another bot** to start from just that text. You can create a recipient from the picker.

1. Edit the question. **Rewrite on iPhone** uses only the current text and both bot names, even when either chat normally uses an external model. You can undo the rewrite.
2. The recipient uses its own model, instructions and matching skills. A quoted passage alone cannot activate a skill. Saved memories are off for each new request. Turn them on only if you want the recipient’s preferences to inform the shared answer.
3. Tap **Review message** to inspect the exact text, instructions and model. An external connection also shows its endpoint. **Send once** allows one reply. No other messages, files or sender preferences are forwarded. Cancel to leave the original draft intact.
4. Tap the names above a message to switch to its copy in the other chat. Stop from either side. Long-press a completed reply to ask a follow-up, or choose **Review again** after a failure. Each requires fresh approval.

Both chats keep their own copy of the question and reply. Neither copy enters later model context automatically. Resetting or deleting one chat leaves the other copy in place and removes the link. To remove both copies, clear both chats.

## Optional direct models and CLIProxyAPI

Open **Settings → Models → Connect a model**. Choose Chat Completions, Responses, Messages or Ollama, enter the provider’s base URL and optional key, then type a model ID or tap **Browse models → Fetch models**. This sends only a list request and any entered key to the selected host. Some providers list only part of their catalog or require a manual model ID. Choosing an ID fills the field. Tap **Save** to finish. Select that connection from the bot’s profile. There is no automatic switch on save. Confirming a send allows the named provider to receive the message, recent conversation, instructions, applicable memories and current file excerpts. A provider may charge for use or retain data.

The CLIProxyAPI preset uses Chat Completions at `http://127.0.0.1:8317/v1`. The [default proxy port is 8317](https://help.router-for.me/configuration/options). On a physical iPhone, loopback means **that iPhone**. A proxy running on a Mac or PC needs its own trusted HTTPS URL, such as `https://proxy.example.org/v1`. Cleartext LAN endpoints, embedded credentials and redirects are rejected. Open Bot has no bundled proxy and needs none for local operation. A selected proxy can forward requests to other providers.

## Storage and privacy

Workspace records and imported file copies use iOS file protection and are excluded from app backups. API keys use non-synchronizing, device-only Keychain items. Neither the account nor the key is needed for Apple Intelligence. Explicit memory commands and offline tool output are excluded from automatic model history. A normal conversation may still discuss a remembered fact. Removing a memory cannot recall previously sent text.

Delete a bot to remove its local chat, files, notes and routines. Delete a model in Settings to remove its Keychain entry. Export chat text through the share sheet before deleting anything you need. The app has no analytics endpoint.

## Developer checks

Run from the repository root on a Mac with Xcode selected. The Swift package covers core logic and protocol handling without downloading a model. The packaging script prepares the offline dependencies automatically. The first device build needs about 575 MB of downloads.

```sh
swift test --package-path ios --scratch-path build/ios-work/SwiftPM --jobs 2
OPENBOT_IOS_APPLE=1 swift test --package-path ios --scratch-path build/ios-work/SwiftPM --jobs 2
node ios/Scripts/test-proxy.cjs
OPENBOT_IOS_APPLE=1 node ios/Scripts/test-proxy.cjs --all
ios/Scripts/test-offline-model.sh
ios/Scripts/package.sh
ios/Scripts/verify.sh build/ios-work/release/OpenBot-0.3.0-iPhone-unsigned.ipa
```

The second command opts into one real arithmetic request to the Mac’s on-device model through the same Swift driver. The optional Node test uses a temporary loopback endpoint with synthetic data to exercise all four wire formats and reject redirects. The fourth command runs both checks together with the full Swift suite. The offline model script verifies real Qwen generation, streaming, cancellation, input limits and a fresh reply after stopping. Node is only a test tool. Neither Node nor a companion app is part of the IPA.

For an Apple Silicon iPhone simulator build, install CMake 3.28 or newer, then run `ios/Scripts/prepare-model.sh --simulator` once. This adds a simulator slice built from the same pinned source as the device runtime. Run the OpenBot scheme tests on an iPhone 17 Pro simulator using ⌘U.

The tests use disposable storage. The default chat and explicit Qwen tests request real offline generation. A separate Apple Intelligence test checks the system model and reports a skip if the device lacks its assets. Other chat interaction tests use deterministic replies. The activity test publishes real ActivityKit state and verifies both intent handlers with synthetic input. Tests never request the microphone or use provider accounts. Use a paired iPhone for audio routing, speech, Lock Screen authentication and device-specific model availability.

The release packaging script checks both arm64 iPhone binaries, model and runtime digests, notices and extension metadata. It rejects simulator fixtures and signing materials and writes the unsigned IPA to `build/ios-work/release/`.
