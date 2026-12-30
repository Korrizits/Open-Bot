# Open Bot · Windows handoff

Paused December 29, 2026. Resume on **feature/iphone-model-files**. The latest source is ahead of main and includes the browser branch changes, including the Mail fix (equivalent commits 8b7bbd7 and 0f42e5c). No merge or release was requested at the pause.

## Start in Windows PowerShell

Use Git and Node.js 22. Run these commands in a fresh folder.

```powershell
git clone --branch feature/iphone-model-files https://github.com/Korrizits/Open-Bot.git
cd Open-Bot
npm ci
npm run check
npm test
npm run audit:release
```

See [the project guide](README.md) for desktop downloads and [the iPhone guide](ios/README.md) for model preparation, signing and test commands. Windows can edit and test the portable code. Use macOS and Xcode 26 for the iOS simulator, device build and signing.

## Goal and checkpoints

The priority is a standalone iPhone workspace closely matching Grok Bot mobile. Keep bot-to-bot work automatic, preserve drafts, support browser takeover and persistent site data, and run CLIProxyAPI inside the app. Local models can work offline. Hosted providers and live websites still need internet. Grok's cloud computer, continuous background execution and full feature parity remain unverified or unavailable.

- [Main and the 0.6 release](https://github.com/Korrizits/Open-Bot/releases/tag/v0.6.0) are the last published iPhone baseline. [0.3](https://github.com/Korrizits/Open-Bot/releases/tag/v0.3.0) includes the Windows and Mac installers. The old 0.3 IPA contained local build paths. Later builds strip them.
- [Draft PR 8](https://github.com/Korrizits/Open-Bot/pull/8) adds page control, table calculations, a minimized browser, Mail improvements and 31 provider presets. 211 Swift checks passed. The native bridge tested request construction locally and six public catalogs. The iPhone 17 Pro simulator passed 65 of 67 cases. Apple Intelligence was skipped and Mail discard failed. The fix was pushed. Its retry had no confirmed result at pause.
- Source through 82b1199 adds GGUF imports, independent bot models, file excerpt handoffs, 40 provider presets, Mail attachments, saved tabs, tab comparison and reviewed website field drafts. Early model checks used real Qwen and SmolLM2 on Mac. The combined changes still need compilation and full tests. Paid providers, signed-in sessions and physical Dynamic Island behavior have not been verified.

## Resume in order

1. Check Windows CI and rerun OpenBotUITests/testEditMailCardWithoutSending. Validate PR 8 before merging. Reconcile the duplicate Mail fix when integrating the newer branch.
2. On Mac run the iPhone guide's preparation and verification steps, including native proxy, offline model import, ios/Scripts/test-browser.sh and ios/Scripts/test-simulator.sh --prepared --system-tools --live-web. Exercise both new and existing workflows. Record skips and failures.
3. Verify the device IPA, bundled model, framework, Share and Live Activity extensions and SHA-256 before release. Keep the existing app identifier and signing account. The last confirmed phone install was 0.3. Use Wi-Fi only for the requested update, with the paired phone unlocked. Verify the installed version and launch.
4. The optional [macOS CI proposal](docs/handoff/macos-ci.patch) preserves the changes from local commits 6db8e6f and 3ed72fe as text. GitHub rejected workflow changes with the current OAuth scope. It is inactive and requires separate review and workflow authorization.

No credentials, personal workspace, signing material, private vendor UI, generated model files or raw device logs belong in this repository. Restore provider access locally. Keep private app files on the original Mac.
