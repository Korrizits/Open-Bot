# Release notes

## 0.10.3 - Windows, macOS and iPhone

- Sign in to supported providers from Models on Windows and Mac. Open Bot starts the bundled CLIProxyAPI helper and lists available models.
- Choose Get started to download and verify the desktop interface in one step. Existing local copies are still supported.
- The iPhone app and both extensions move to build 13 with the same features as 0.10.2.

## 0.10.2 - Windows, macOS and iPhone

- Send a research request once to the current on-device bot, even when the chat remembers website data. Saved-session excerpts for hosted models and other bots stay in a draft.
- Open eligible HTTPS links from saved documents in the chat browser. Reveal named text popovers and standard disclosures without running a button's click handler.
- Fill a blank website field from the editor in one tap. Saving a page offline now leaves the browser interactive.
- ChatGPT setup and model settings explain that tapping Send shares your message directly with the selected provider.

## 0.10.1 - Windows, macOS and iPhone

- Find text on a page in the iPhone browser. Ask a bot to follow links and expand a section on the destination page in one request.
- Name links in the order you want the bot to follow them. The phone matches visible links locally and pauses if it can’t find a unique match.
- Open saved links, browse the model list after ChatGPT sign-in and test a model without a second prompt. Testing a connection keeps the chat draft intact.
- Windows and Mac users who enabled automatic updates in 0.10.0 can install this release on quit. The iPhone download still requires signing.

## 0.10.0 - Windows, macOS and iPhone

- Enable automatic desktop updates to download a verified installer and apply it after quitting. You can also choose **Install on quit** for a single upgrade.
- Check for iPhone releases in Settings or enable daily checks. Sideloaded updates still need to be signed and installed manually.
- Verify desktop packages using a signed checksum list. Automatic checks start disabled so offline workspaces can stay offline.

## 0.9.0 - Windows, macOS and iPhone

- Send to the selected iPhone model directly. Tapping Send includes eligible attached photos. Long-press Send to send text only.
- Start supported web research from chat. Hand control back on the same page to resume unfinished actions. Saved-session excerpts stay in a draft.
- Enable notifications per chat. iOS can grant an active reply extra time and wake Open Bot for on-device routines. Timing depends on iOS and data availability.
- Read bot exchanges in updated chat bubbles with centered timestamps and file cards.
- Keep the final visible text from a desktop Gemini reply that reaches its output limit.

## 0.8.0 · Windows, macOS and iPhone

- Download all three builds and one SHA-256 checksum list from the same release. Earlier source revisions remain available through Git tags.
- Start a fresh Windows workspace with the included Qwen model. Existing workspaces keep their model choices. Desktop first launch still requires a verified interface import.
- Import compatible GGUF models on iPhone, assign them to bots and share selected files with teammates. The bundled model works offline without an account.
- Choose among 40 iPhone provider presets. Hosted connections use the phone's embedded CLIProxyAPI translation library and need internet access. Incomplete replies retain the text received before a provider's output limit.
- Use the iPhone browser to search within a site and calculate totals from a table. Review a Mail draft and discard it without sending.

## Desktop 0.4.0

- Keep cookies and site storage for selected chats. Temporary browsing remains the default. Link prompts identify the chat and disclose saved sessions.
- Queue approved assignments while a bot is working. Cancel from the sending chat without interrupting the earlier task.
- Choose from the iPhone provider presets, use native Gemini and enter region or account details for supported services. API access depends on your provider.
- Verify the 1.16.1 interface on first launch. Updates list packages for the current desktop platform.

## 0.6.0 · iPhone

- Send selections, photos and files to an on-device bot from the iOS Share sheet. Open shared links in the browser after checking the destination.
- Give chosen bots access to one signed-in browser for a task. Manage cookies separately for shared and personal browsing.
- See article previews with the answer that cites them. Turn previews off and clear the images in Browser settings.
- Connect five custom API formats through the phone’s embedded CLIProxyAPI library. Test saved models with a short prompt, refresh the model list and replace API keys in place.
- Sign in to Hugging Face with your own public device client or use an inference token.
- Choose a language and time zone. Ask for a local date or time offline.
- Check an Apple Home accessory and confirm changes from the phone. HomeKit and the Share inbox need matching signing capabilities. A local clipboard fallback is available for sharing.

## 0.5.0 · iPhone

- Reply in a thread and return to it through chat, search or a linked bot answer. Keep separate drafts in each conversation.
- Let an assignment wait for a busy bot. Cancel it from either chat while the earlier task continues.
- Browse in four WebKit tabs, compare chosen URLs, follow another result after reaching a dead end, read PDFs and keep articles offline.
- Ask the browser about a site by domain name. Keep table headers with each row, filter the rows and save a selection as CSV.
- Choose an optional 1.5B Qwen model for offline replies. Watch download progress, cancel or remove it from Models.
- Choose recognized text alone or send resized photos to a connected vision model for a single turn.
- Keep voice calls under the chat header. Play local voice memos, reveal the transcript, seek, change speed or export a WAV.

## 0.4.0 · iPhone

- Let bots message one another directly. Follow the exchange from either conversation, stop the task from either side and return to the original answer. Use a specialist for research without replacing its unsent draft.
- Open a real WebKit browser on the phone. Search a site, let a bot follow links, take over, resume and save cited excerpts. Optionally keep website data for one chat and clear it by domain.
- Choose a ChatGPT account, authorize OpenRouter or configure a provider directly. The embedded CLIProxyAPI library handles local translation. The 26 presets and custom connections support five request formats. Hosted inference still requires a network connection and appropriate credentials.
- Manage phone access from Settings. Find openings, review an event in Calendar, edit reminders, choose contact details, share a location, run an AlarmKit countdown and prepare an editable draft for Mail.
- Search conversations and saved work, import selected memories and keep editable pages with revision history and Markdown or PDF export.
- Choose local routine execution while the app is open, review recent runs or use a notification. Missed runs catch up at most once when you return.

The [unsigned iPhone package](ios/README.md#get-it-onto-a-phone) includes the offline model and Live Activity extension. Keep the signing account and app identifier consistent when updating. The corresponding [desktop source](https://github.com/Korrizits/Open-Bot/tree/v0.3.0) was at 0.3.0.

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

The [desktop packages](desktop/README.md) use separate local profiles from Windows 0.1.11. They leave older installs and conversations in place. The original Windows worker, CLI sign-in and remote-computer workflow remain available in [0.1.11](https://github.com/Korrizits/Open-Bot/tree/v0.1.11).

### Packaging

The Mac app uses an ad hoc signature without notarization. The Windows installer is unsigned. The desktop packages omit proprietary interface files. Compare each downloaded package with the release's SHA-256 list before opening it.
