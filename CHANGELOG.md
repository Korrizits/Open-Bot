# Release notes

## 0.3.0

Open Bot now has standalone applications for Apple Silicon Macs, Windows x64 and iPhones running iOS 26 or newer.

### iPhone

- Start offline with no app server or account. Use Apple Intelligence, the bundled Qwen 2.5 0.5B model or built-in text tools. Choose separately for each bot.
- Create bots, set roles, chat in groups, mention members, save memories and enable skills. Share an individual reply through the system sheet.
- Try on-device dictation and voice chat. Follow progress and return to a conversation from a Live Activity on the Lock Screen or supported Dynamic Island.
- Review contacts, calendar and reminder actions on the phone. Use local notification reminders and Shortcuts.
- Connect a provider or CLIProxyAPI and browse model IDs on request. Save credentials in the device-only Keychain.

The [device archive](ios/README.md#get-it-onto-a-phone) is unsigned. Sign the app, its model framework and the embedded Live Activity extension. The app and extension require provisioning.

### Mac and Windows

- Import the verified 1.16.0 desktop interface from an approved local copy or explicit first-launch download. Reopen offline with a verified local cache.
- Choose a different connection per bot, or use the workspace default. Mac supports Apple Intelligence. Windows prompts for a model before the first generation.
- Direct group replies, ask another bot to review an approved task, interrupt generation, duplicate a profile, reset a conversation, and create a routine from chat.
- Read searchable PDFs and text from Word, Excel and PowerPoint files. Save completed replies to Markdown, plain text, PDF, Word and Excel tables.
- Review public pages in an isolated browser, edit excerpts and approve what goes to the model. Use local speech and private completion alerts.

The [desktop packages](desktop/README.md) use separate local profiles from Windows 0.1.11. They leave older installs and conversations in place. The original Windows worker, CLI sign-in and remote-computer workflow remain available in [0.1.11](https://github.com/Korrizits/Open-Bot/releases/tag/v0.1.11).

### Packaging

The Mac app uses an ad hoc signature without notarization. The Windows installer is unsigned. The desktop packages omit proprietary interface files. Compare each downloaded package with the release's SHA-256 list before opening it.
