# Open Bot for iPhone

Open Bot is a native SwiftUI app for iOS 26 and newer. It has its own workspace, icon and controls. The chat layout and workflows take cues from the [Grok Bot iPhone app](https://apps.apple.com/us/app/grok-bot/id6794501026) and [mobile guide](https://docs.grok.com/grok-bot/mobile). It runs independently of the desktop app.

**Choose Use on device.** A fresh install can answer in airplane mode. No Open Bot account, application server, proxy or computer is required to chat. Open the bot’s profile to change its model.

| On-device choice | Behavior |
| --- | --- |
| **On device** (default) | Uses Apple Intelligence when ready. If the model is disabled, unsupported, missing its assets or silent for the first 20 seconds, the built-in Qwen model can answer locally. A refusal or a partially generated response never triggers a switch. |
| **Apple Intelligence** | Uses only Apple’s [on-device Foundation Models framework](https://developer.apple.com/documentation/foundationmodels) on a [supported iPhone](https://support.apple.com/en-us/121115) with the system model enabled and downloaded. |
| **Qwen 2.5** | Uses only the included [Qwen2.5-0.5B-Instruct](https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF) Q4_K_M weights and [llama.cpp](https://github.com/ggml-org/llama.cpp/releases/tag/b13791) in the app. The weights take about 491 MB. No additional model download is required. |
| **Qwen 2.5 1.5B** | Download the [larger Q4_K_M model](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF) once under **Settings → Models**. The 1.12 GB download defaults to Wi-Fi. Keep the app open for the transfer and check, then choose the model in a bot’s profile. It needs more memory. Removing it switches those bots to the included Qwen model. |
| **Local model files** | Import a compatible GGUF instruct model from Files. The bot uses that exact local copy. A missing file or incompatible model stops the request. |

Qwen works best with short requests. It can make mistakes. This build reserves 512 of its 4,096 context tokens for the answer, drops older history when needed and asks for a shorter message if the current input cannot fit. It does not load arbitrary models from attachments. You can use the local tools, notes, files, search and routines without invoking either language model. See [model and runtime licenses](OpenBot/ModelLicenses.txt).

## Import your own model

1. Get a single GGUF v3 file from a publisher you trust and check the license. For a small starting point, look for a quantized Q4_K_M instruct model. The app supports a subset of Qwen 2 and 3, Llama, Gemma 2 and 3, and Phi 3 models with compatible tokenizers and chat templates. A file must be at most 1.7 GB and 2.1 billion parameters and support at least 4,096 context tokens. Some variants exceed the phone’s memory or have unsupported tensors.
2. Open **Settings → Models → Local model files → Choose a GGUF file**. Give it a name. If the publisher lists a SHA-256 checksum for that exact download, paste it before importing. Keep enough room on the phone for a private copy. The original stays in Files.
3. Open the imported entry and choose **Test on this iPhone**. This sends a short example only to the local model. When you are happy with the result, tap a bot to assign the file. You can also choose the model in a bot’s profile. Different bots can run different models.
4. To free space, choose **Remove local copy**. Review which bots will switch back to the included Qwen model. Chats and the original file stay intact.

Open Bot checks the structure and digest of each file. These checks cannot establish who made the weights. Import only models you trust. Files chosen as chat attachments cannot load a model.

## Get it onto a phone

The GitHub release includes an **unsigned device IPA**. A stock iPhone requires an Apple signature and provisioning for the app and its embedded Live Activity and Share extensions. The embedded model framework must be signed too. An unsigned IPA cannot be installed by opening it in Files.

### Install a release

Download the iPhone IPA and `SHA256SUMS.txt` from the same [GitHub release](https://github.com/Korrizits/Open-Bot/releases). Compare the IPA's checksum with the value in that file before signing. On a Mac you can run `shasum -a 256 Open-Bot-0.9.0-iPhone-unsigned.ipa`.

If you use [Sideloadly](https://sideloadly.io/), select the paired iPhone, load the IPA and use Apple ID signing. Keep both extensions enabled to use Live Activities, Dynamic Island and the Share sheet. Leave file sharing off to keep the workspace private. A paired phone with Wi-Fi sync enabled can install over the local network. Unlock it if prompted. With a free Apple account the signature lasts seven days, so refresh the same app with the same account before it expires.

**Signing capabilities.** Apple Home needs the HomeKit entitlement. Direct sharing needs a matching App Group for Open Bot and its Share extension. If your account or signing tool omits these capabilities, Apple Home may be unavailable and you can still use the clipboard option in the Share extension. See [sharing from another app](#share-from-another-app).

When you update, keep the same signing account and app identifier. Deleting the old app can remove your local workspace. If signing fails, review the reported certificate or provisioning limit before changing any signing settings.

**Check for updates.** Open **Settings → App updates** to check the latest stable release on GitHub. Automatic checks are off by default. When enabled, Open Bot checks when the app becomes active, at most once a day. The request sends no chats, model keys or files. A banner in the conversation list links to the release when a newer iPhone IPA is available. Dismissing the banner hides that version only. A sideloaded iPhone app cannot sign and install its own replacement. Install the new IPA over the existing app using the steps above.

On first launch, tap **Use on device**. For a quick offline check, select **Qwen 2.5** under the bot's name, save, disconnect from the network and ask a short question. The weights are included in the app.

### Build from source with Xcode

Use a Mac with Xcode 26 or later. From the repository root, prepare the offline model and the native proxy library. The scripts download pinned dependencies under `build/` and check their digests. The second script also runs the Go tests, builds the library for iPhone, Apple silicon Simulator and Apple silicon Mac, and writes the license bundle.

```sh
ios/Scripts/prepare-model.sh
ios/Scripts/prepare-proxy.sh
open ios/OpenBot.xcodeproj
```

1. Select the OpenBot scheme.
2. Add your Apple Account in Xcode Settings. Under Signing & Capabilities select your team for OpenBot, OpenBotActivity and OpenBotShare. Leave automatic signing enabled.
3. If Xcode requests a unique identifier, set the project’s `OPENBOT_BUNDLE_ID` build setting to your own reverse-DNS identifier for Debug and Release. The extension IDs inherit it with `.activity` and `.share` suffixes. Configure `group.<your bundle identifier>` for the app and OpenBotShare. Enable HomeKit on the main target for Apple Home.
4. Choose your paired iPhone, enable Developer Mode when prompted, and run with ⌘R. Apple documents [running on devices](https://developer.apple.com/documentation/xcode/running-your-app-in-simulator-or-on-a-device) and [signed distribution](https://developer.apple.com/documentation/xcode/distributing-your-app-for-beta-testing-and-releases).

No signing material is checked in. For an independently signed export, archive the OpenBot scheme in Xcode and export using a distribution method available to your team. Keep both extensions and the llama framework embedded and signed.

If all three targets already have working local signing profiles, you can use the archive script from the repository root. Supply your Apple Team ID and your own bundle identifier. A third argument can point to an existing Xcode export options plist for a local signed IPA.

```sh
ios/Scripts/archive.sh "$TEAM_ID" "$BUNDLE_ID"
ios/Scripts/archive.sh "$TEAM_ID" "$BUNDLE_ID" /path/to/ExportOptions.plist
```

This script leaves private archives under `build/ios-work/personal`, separate from the public unsigned release. It does not register devices or ask Apple to issue certificates. Export eligibility depends on the provisioning and distribution method available to your Apple team.

## In the app

- In **Settings → Language & time**, pick a preferred language for replies and speech. You can choose a time zone or follow the phone. Try `/time Tokyo` or `/date` offline. Turn on **Include date and time in prompts** to share the current date, time and offset with selected models.
- Tap the bot name in the chat header to edit a bot’s name, shape, color, role and model. Duplicate a role without copying chat, learned memory or files. Copied routines start paused.
- Use **+** on the Bots screen to create bots or a group of two to six. Long-press a conversation to pin, hide, duplicate or mark it unread. Search covers messages, bots, groups, files and routines.
- In groups, type `@` to choose one or more members. Replying to a bot addresses it. An ordinary message or `@everyone` includes all members in sequence. Earlier replies appear in later members’ context.
- Formatted replies keep ordered lists, headings and code blocks legible. Copy, quote and save work with the original answer. A completed routine also offers a text file in the conversation, named for the routine.
- Touch and hold a completed message and choose **Reply in Thread**. The main chat and each thread keep separate drafts, quotes and attachments. Tap the reply count on a message or choose **Chat actions → Threads** to return. In a group, a thread under a bot’s message addresses that bot unless you mention a different member.
- In 0.9.0, **Send** goes straight to the configured model, including ChatGPT. There is no extra per-message confirmation. Hosted requests can use credits. Long-press Send to ask the model instead of opening a suggested phone tool.
- Send a follow-up to redirect a reply. Tap stop or send “Stop now” to end it. Long-press a message to react, select text, quote, copy, share, or hear it read aloud.
- Use **Save as Text** on a message to export it to Files. Save an answer as a page to edit it, recover a previous revision or share a PDF or Markdown copy. Find pages, sources and files in **Chat actions → Library**.
- In **Settings → Import memory**, choose a bot, paste text or open a text, Markdown or JSON file, then select which entries to keep. Review duplicates and available space before saving.
- Try “Remember that Friday is free”, “What do you remember?” and “Forget Friday”. Personal memories stay out of group instructions. Resetting a chat preserves its profile, memory, files and routines.
- Try “Save a skill called Brief: List the decision and next steps.” Mention Brief in a message to load that skill’s instructions. Skills do not execute code.
- Use **+ → Offline tools** for local summary excerpts, possible action items, word counts and notes. Commands work on typed text, quoted messages or attached excerpts. `/help` lists them. `/note` and `/notes` save and list notes within the current conversation.
- In Files or another app that offers **Open in**, choose **Open Bot** for a supported photo, PDF or text file. Pick a conversation to add a copy to its unsent draft. Cloud file providers may download the original on demand.
- Add photos, camera images, UTF-8 text or readable PDFs with **+**. Tap a file to review the extracted text. Each message accepts four files, up to 12 MB each. Vision reads image text and suggests labels locally. Each excerpt is capped at 4,000 characters. Apple Intelligence can require a shorter total prompt.
- In a private chat with a connected model, **Send** includes attached photos as resized JPEGs (1,280 pixels on the long edge, up to 1 MB each). Long-press Send and choose **Send text only** to use recognized text and labels instead. Choose a vision-capable model for images. Local models use on-device recognition.
- In an individual chat, open **+ → This iPhone** or **Settings → Connected apps**. Choose the contact details, events or reminders to put in a draft. Calendar and reminder changes use your phone’s accounts. A location request can add a one-time position with the accuracy allowed by iOS.
- Choose **+ → This iPhone → Apple Home** to connect and select an accessory. Check its current state, review a change and confirm. Sensitive changes such as unlocking a door also require device authentication. The phone checks the accessory again before applying the change. A private status in chat stays out of the model’s context.
- Try “Book a 30-min intro with Jordan next week. Prefer mornings.” The app looks for openings locally and rechecks a chosen time before opening the system event editor. Save there to add it to the calendar. This does not invite Jordan.
- Ask to start a timer or set an alarm. Confirm before scheduling with AlarmKit. You can pause or resume a countdown and cancel alarms created by Open Bot.
- Try “Draft an email to paul@example.org about Friday.” The card lets you correct the subject and text before opening Mail. The address comes from your request. Choose **Edit → Add attachment** to include a file from this chat or a saved page as Markdown. Choose up to four items totaling 12 MB. The Mail editor receives the complete file copies. A changed file or page must be selected again. **Share draft text** leaves out attachments. You can discard local edits and keep the original reply. Use Apple Mail to save, send or cancel. When Mail accepts a message, the card shows the handoff status. Check Mail for delivery and any edits you made there.
- Try “Every weekday at 8am, plan my morning”. Open **Set up a routine** to edit the time, time zone and prompt. Choose **Remind me** for a notification or **Run on iPhone** for a local bot. Automatic runs use the foreground app or an opportunity granted by iOS Background App Refresh. If several times pass while it’s closed, only the most recent eligible run can catch up. Use **Run now** to test and open the history to see the reply. Your unsent draft is preserved.
- Dictation requires a supported on-device speech language and microphone permission. Voice chat uses an individual bot with its on-device model. Dictation, voice and ongoing replies can show Live Activities on the Lock Screen and supported Dynamic Islands. They expose progress and elapsed time. Tap to open the current chat. Expand for Cancel, End, Stop or Send. Send requires authentication, local processing, a nonempty transcription and an empty draft.
- Ask “Send me a voice memo about the route” or hold a bot reply and choose **Create voice memo**. Press play to hear it, drag along the waveform to seek, or tap the speed. Use the menu to prepare the audio silently or save a WAV file. Speech is created locally from the transcript. Each memo supports up to 3,000 characters and five minutes. Longer replies still support **Read aloud**.
- Tap the voice chat control below the header to expand the call. Minimize it to read the chat. End the call there, press the Action Button shortcut again or leave the conversation.
- Voice chat pauses when you leave the app. Dictation normally stops for review. With **Settings → Continue dictation in background** enabled and a Live Activity active, a dictation you start can continue for up to 56 seconds total. You can cancel from the Live Activity. iOS controls [background audio](https://developer.apple.com/documentation/avfaudio/avaudiosession/category-swift.struct/playandrecord) and widget presentation.
- Shortcuts include List Bots, Send Message, Start Dictation and Start Voice Chat. The primary bot is the default. Send Message opens a draft for review if a destination is external, work is ongoing or the chat already has a draft. Siri itself follows your Apple settings.

## Share from another app

Use **Share → Open Bot** for one selection, web link, photo, PDF or text file up to 12 MB. Add an instruction and choose a visible bot. With a matching App Group, the extension saves the item on this iPhone for up to 24 hours. A send to an available on-device bot runs when you next open Open Bot. Your existing draft stays in place. Choose **Save as draft** to hold it instead. Links always require a browser decision. A changed recipient, a busy bot or a hosted model may require review in **Bots → + → Shared items**.

If the shared inbox is unavailable, copy the item in the extension, then choose **Bots → + → Shared items → Paste** in Open Bot. The copy stays on this phone for up to five minutes. Other apps with clipboard access can read it. Review and add it to a draft before sending.

## Messaging another bot

Create at least two bots. Give a bot named Robin a role, such as research. In a private chat with the first bot, send “Ask Robin to compare these ideas” with the ideas, or use `@Robin` and a task. The first bot messages Robin, receives the reply and uses it to finish the task. A local handoff starts with the original send. A model can also choose to consult a teammate when its role fits. Smaller models may need an explicit name.

- If the requested bot is busy, its new assignment can wait. Cancel the waiting assignment from either side without stopping the earlier task. Circular waits are refused. The app does not replay the queue after restarting.
- Follow the arrow between bot names to see the other side. Both chats keep the question and reply. Stop from either chat. An unsent draft in the other chat stays put.
- Each helper has its own role, skills and model. The exchange shares the task and any explicitly attached research excerpts. It doesn't copy a bot's whole history or personal memory store into the other chat. Consider the wording of a question before involving a model outside the phone.
- Attach up to four files and name a bot in your request, for example “@Robin check the prices in this PDF”. Only the name and extracted text of each chosen file go to the named helper. Both chats keep readable copies of the excerpts. The original document, photo bytes, and other files stay with the first bot. Removing the document later leaves the shared excerpts in place. Selected iPhone details stay in their own chat.
- A task can include up to four requests and three bots along any one path. The same bot cannot reappear on that path. A web or file assignment goes only to the named bot. To keep a task with the current speaker, include “Don’t message other bots”.
- The default roster excludes other online connections. Naming an online recipient explicitly or enabling **Settings → Bot messages → Include other online models** can send work to additional providers. Check bot profiles before sending.
- To write the exact question yourself, use **+ → Message another bot** or long-press a completed message and choose **Ask another bot**. This separate mode lets you rewrite locally, inspect the destination and opt into the recipient’s saved memories for one reply.

Clearing one chat leaves the other copy in place. To remove both copies, clear both chats.

## Background work and alerts

In 0.9.0, tap a bot name and enable **Notifications** to get a private alert when a reply finishes in the background. Tap the alert to return to that chat. The alert omits the prompt, bot name and reply. Allow notifications in iOS Settings if needed.

iOS may grant a running reply extra time when you switch apps. It can stop the work when that time ends. For scheduled work, choose **Run on iPhone** with a local model and enable Background App Refresh. iOS decides when to wake the app. Locked data, power settings and force-quitting can prevent a run. Opening the app checks for the latest missed occurrence. No remote worker runs while the phone is asleep.

## Browse the web

1. In a private chat, choose **+ → Browse the web**, paste an HTTPS address or ask a question such as “Search www.python.org for asyncio”. For a named assignment, try “Ask Robin to read https://example.org and summarize the page”.
2. Sending a supported research request starts browsing directly. For manual browsing, check the destination or search engine. Choose a limit of one, two or four pages, then tap **Let [bot name] browse**. The phone uses WebKit to open pages. A local model can return to other results it saw during the same search. Taking over clears that list. A site search uses your terms and a supported search field on that site.
3. Use **Take over** to navigate yourself, complete a sign-in or deal with a site prompt. Hand back control when the page is ready. You can also use **Find on page** or **Use page** to choose and edit an excerpt yourself.
4. Tap **Send** once to research and answer using the configured model in a temporary session. With saved website data, the same on-device bot can also answer directly. Excerpts from saved sessions destined for a hosted model or another bot stay in your draft, as do manual captures. Tap a source to read the saved excerpt later, even offline.
5. **Read in Open Bot** lets you revisit a citation with this chat’s browser. Reopening the site may show different information. Your existing draft stays unsent. Use the compass button to open the site in the system browser instead.
6. Tap a public HTTPS link in a saved page or an older revision to open it directly in the chat’s browser. This leaves your draft alone and starts no model request. Links that require the system browser still show the destination before you leave Open Bot.

**Control link choices.** Ask “Read example.org and don’t follow links” for a single page. To follow a path, try “Open example.org and follow the Guides link, then tap Pricing.” You can also say “Click Pricing on example.org.” Put labels containing “and” in quotes. The phone matches each visible link on the current page without asking a model to choose. It pauses if there’s no unique eligible match. Tap and click requests follow links by default. For a text disclosure, say "Tap the Parking fees button" or "Expand Parking fees". Open Bot can reveal a standard HTML disclosure or a native popover without clicking a scripted button or submitting a form. A task can read the starting page and up to three more pages. Other link choices are checked against the topic on the phone.

**Use page controls.** Try “Open example.org and scroll to the bottom” or “Open example.org and tap Pricing, then expand Annual plans.” You can combine up to three page controls with named links. Each control runs on the page reached at that point in the request. In the browser, choose **Page controls** to find text, scroll, jump to a named heading, expand a standard disclosure or ask the bot about that page. These actions can load more content. The bot stops for a changed page or a challenge. A question asked inside the browser adds the evidence to your draft.

The down arrow above the page lets you check earlier messages while the bot browses. Tap the website to expand it, or **Take over** to stop the bot and navigate yourself. Closing the browser ends its tabs.

**Write in a website field.** Open **Page controls** in an ordinary private chat and choose an available blank writing field such as Feedback. You can type a draft yourself or ask the bot to write it locally from your instructions. Check the text and destination in the editor, then tap **Fill field** once. The site can receive the text immediately, even if you never press Submit. Never include passwords, access codes or payment information. The app skips unsupported fields, protected pages and fields that change before filling. You complete any submission yourself.

**Read tables.** Try “Read www.w3.org/WAI/tutorials/tables/one-header/” for an example. For a specific set of rows, open the site and choose **Use page → Tables on this page**. Filter the rows, select the ones you need, then choose **Use rows**. This replaces the suggested excerpt. Review it and tap **Attach** to return to your draft. **Save selected rows as CSV** opens the system file picker instead.

**Calculate from a table.** Ask “What is the average Fee on example.org?” with an actual page address and an exact column name. For one complete table with an unambiguous format, Open Bot can total, average or compare values on the phone. A private on-device chat gets a calculated answer with a citation. If a page includes summary rows, multiple possible columns or unclear formatting, choose the column and rows yourself. The analysis view offers two decimal conventions, shows excluded values and can attach a summary without the full table.

The browser reads visible HTML table cells, including many merged headers. It can recognize up to six tables per page with up to 120 rows, 12 columns and 240 characters per cell, subject to a shared text limit. Very large tables, complex layouts, charts and data not loaded on the page may be incomplete. Automatic reading keeps column names alongside values. As with prose, the bot receives a bounded excerpt. Double-check important figures against the site.

**Compare sources.** Try “Could you compare example.org and example.com?” or give the full links. The bot reads up to four distinct public HTTPS pages in the order you give them. It skips unrelated links. An explicit link to a PDF with a known size up to 12 MB and 200 pages opens as selectable text. Password-protected PDFs and image-only scans need another format.

**Tabs and offline reading.** Open **Tabs and offline pages** to switch between up to four tabs in this session. Closing the browser closes the tabs. Use **Browser settings → Save for offline** to keep up to 120,000 characters of readable page text in this chat. Reopen it from the tab list without loading the website. Sharing a passage adds a short excerpt to a draft. Removing website data leaves saved copies and chat excerpts in place.

**Compare open tabs.** Load two different pages and choose **Tabs → Compare tabs**. Select the pages to compare and preview the suggested passages. Edit the text, then choose **Add to draft**. This uses loaded pages without following any links and leaves your original question unsent. Select separate paths for pages whose addresses differ only by query or fragment.

**Resume a tab set.** With website data enabled, choose **Tabs → Save open tabs**. The list updates immediately. Only public HTTPS reading addresses without query strings or fragments are saved. Some pages may reopen differently. Next time, open an empty browser using the same profile and tap **Review saved tab** or **Review saved tabs**, then **Reopen tabs**. Each tab loads when selected. Shared sets are visible to the bots you allow. Use **Forget saved tabs** to remove the set while keeping signed-in sessions.

Private sessions are the default. Turn on **Keep website data for this chat** before opening a site to reuse its cookies and site storage on this phone. **Browser settings → Website data** lists saved sites and lets you remove one domain. **Clear website data** signs you out of the websites in that browser. Switching to private browsing leaves earlier saved data in place. Chat excerpts are separate.

**Share sign-ins between bots.** Choose the bots in **Settings → Browser**, then enable **Use shared browser** for a task. The shared store starts empty and is separate from each chat’s saved sites. A delegated request requires access for both bots. Removing a bot’s access leaves website data in the shared store. You can clear one site or the whole store in Settings.

**Website previews.** A cited page can show a small preview under an answer if a readable article image has loaded. Tap a source for details. Previews are stored separately on the phone. Turning off **Save website previews** under **Settings → Browser** removes the saved images. Previews are limited to bot-controlled private sessions. Taking over a tab disables image capture for the session.

Website requests need a connection. Visiting a site discloses normal browser information and may use that site's saved session. A search engine receives your query. Check excerpts from signed-in pages carefully. Automated reading follows links and supported GET searches. Drafts stay in the editor until you tap **Fill field**. You handle passwords, challenges and form submissions. Some websites block embedded browsers or require manual navigation.

## Connect a model

**Settings → Models** offers several ways to connect. The bundled [CLIProxyAPI](https://github.com/router-for-me/CLIProxyAPI) library translates provider requests inside the app. The phone contacts the selected provider directly. You can use these connections without a laptop, remote Open Bot service or separately running CLIProxyAPI process. A hosted model still runs at its provider and needs internet access. Plan eligibility, billing, rate limits and available models depend on that provider.

| Choice | How to connect |
| --- | --- |
| **Connect GPT → ChatGPT plan** | Choose **Continue with ChatGPT**. Sign in with OpenAI, return to Open Bot and select an eligible model. You can save more than one account or workspace. [ChatGPT sign-in](https://developers.openai.com/siwc/token-sharing-open-source/sign-in) uses your plan or credits for eligible requests. |
| **Connect GPT → API key** | Paste your own OpenAI API key. API usage has separate billing. |
| **Connect a provider** | Choose a preset and enter the provider’s API credentials. For OpenRouter you can instead choose **Sign in with OpenRouter** and review the key’s spending limit and expiry in the consent page. |
| **Connect a custom model** | Configure your own compatible base URL and optional key for Chat Completions, Responses, Messages, Gemini or Ollama. |

Save the connection, then tap the bot name in chat to select it. The phone doesn't switch the workspace to that provider just because you added an account. Review the destinations on each online send. A provider can receive the instructions, recent context, relevant memories, current message and submitted excerpts. A connected service can charge for use, store data or forward a request.

### Provider presets

The preset list includes Grok, xAI, OpenAI, Anthropic, Gemini, Vertex AI Express, OpenRouter, Vercel AI Gateway, Kimi, Kimi (China), Kimi Code, Kimi Code (China), DeepSeek, DeepInfra, Nebius Token Factory, SiliconFlow, Meta AI, Mistral, Groq, Ollama Cloud, Perplexity, Perplexity Agent, Together AI, Fireworks AI, Cerebras, Cohere, Hugging Face, NVIDIA NIM, SambaNova, MiniMax, MiniMax (China), Zhipu AI (China), Z.AI, Alibaba Qwen, Alibaba Qwen (Beijing), Alibaba Qwen (Virginia), Alibaba Qwen Workspace, Amazon Bedrock, Azure OpenAI and Cloudflare Workers AI. See [PhoneProvider.swift](Core/PhoneProvider.swift) for endpoints and formats.

- Select a model ID from the provider when available, or type an exact ID. OpenRouter, Ollama Cloud, Hugging Face, NVIDIA NIM, SambaNova, Vercel AI Gateway and DeepInfra offer public browsing without a key. The app uses published capability data where available to omit non-chat entries. Requesting a private catalog sends the entered credential to that provider. Some catalogs are incomplete or require a key.
- For [Alibaba Model Studio](https://www.alibabacloud.com/help/en/model-studio/base-url), match the key to your region. **Alibaba Qwen** uses Singapore. **Alibaba Qwen Workspace** takes the workspace ID and region and builds the dedicated address. Use the matching key and API endpoint for [Kimi in China](https://platform.kimi.com/docs/api/chat), [MiniMax in China](https://platform.minimax.cn/docs/api-reference/text-openai-api) or [Zhipu](https://docs.bigmodel.cn/cn/guide/develop/openai/introduction).
- [Vercel AI Gateway](https://vercel.com/docs/ai-gateway/openai-compat), [Nebius Token Factory](https://docs.tokenfactory.nebius.com/quickstart) and [SiliconFlow](https://docs.siliconflow.com/en/api-reference/chat-completions/chat-completions) each take their own service credentials. A gateway can send the request to one or more downstream model providers.
- Vertex AI Express, Meta AI, Cohere, Amazon Bedrock and Azure OpenAI use manual model IDs. Choose the appropriate region for Bedrock or enter the resource name and deployment for Azure.
- [Cloudflare Workers AI](https://developers.cloudflare.com/workers-ai/configuration/open-ai-compatibility/) takes the 32-character account ID, a Workers AI token and the full model identifier. The app builds the account URL.
- [Kimi Code](https://www.kimi.com/en/help/kimi-code/models) takes a Kimi Code Console key and an exact model ID. Pick the matching regional endpoint. Use a subscription for [personal, interactive requests](https://www.kimi.com/en/help/kimi-code/community-guidelines). The separate Kimi preset takes a Moonshot API key.
- [Perplexity](https://docs.perplexity.ai/docs/getting-started/overview) offers separate presets for Orchestrator chat completions and Agent Responses. Perplexity handles its hosted models and any server-side tools.
- ChatGPT and OpenRouter have browser sign-in flows. For **Hugging Face**, choose a token or **Sign in with Hugging Face**. The [device code flow](https://huggingface.co/docs/hub/en/oauth) requires your own public client ID with device authorization and Inference Providers access. No client secret is required. Other presets use API credentials. A consumer subscription does not necessarily grant API access. The app does not import credentials from desktop clients.
- Reopen a connection to update its model or replace an API credential. **Test connection** immediately sends a short sample without your messages or files. The provider can bill the test. The app discards the reply. **Browse models** requests the catalog directly using a key when required. Completing ChatGPT sign-in loads eligible models automatically.
- If you already run an external proxy, give it a trusted HTTPS base URL. `http://127.0.0.1:8317/v1` points to a separate listener on **the iPhone itself**. Leave this custom connection unused for the built-in routes. Cleartext LAN connections, credentials in URLs and model request redirects are rejected.

## Storage and privacy

Workspace records and imported file copies use iOS file protection and are excluded from app backups. Credentials use non-synchronizing, device-only Keychain items. Explicit memory commands and offline tool output stay out of automatic model history. A normal conversation may still discuss a remembered fact. Removing a memory cannot recall previously sent text.

Delete a bot to remove the local chat, files, notes and routines it owns. Delete a connection in Settings to remove its saved API key. Disconnect a ChatGPT account separately. Revoke issued credentials with the provider if you also want them disabled there. Export chat text through the share sheet before deleting anything you need. The app has no analytics endpoint.

## What runs where

Open Bot implements phone-native versions of the workflows described in the [mobile guide](https://docs.grok.com/grok-bot/mobile). It uses its own icon, data store and model selection. It has no Grok cloud workspace, shared desktop, hosted scheduler, organization permissions or cross-device sync. It cannot access another app's private data or run a permanent background model server. Apple Home needs a compatible signing profile, a configured home and access to the relevant accessories. Voice, alarms, Live Activities and access to personal data follow iOS permissions and device availability.

## Developer checks

From the repository root, use a Mac with Xcode selected. The core Swift tests need no model download. The remaining commands fetch build dependencies or run additional integrations as indicated.

```sh
swift test --package-path ios --scratch-path build/ios-work/SwiftPM --jobs 2
node ios/Scripts/test-proxy.cjs
OPENBOT_IOS_APPLE=1 node ios/Scripts/test-proxy.cjs --all
ios/Scripts/test-native-proxy.sh
OPENBOT_IOS_PUBLIC_MODELS=1 ios/Scripts/test-native-proxy.sh
ios/Scripts/test-browser.sh
ios/Scripts/test-offline-model.sh
ios/Scripts/test-optional-model.sh
OPENBOT_IOS_SPEECH=1 swift test --package-path ios --scratch-path build/ios-work/SwiftPM --filter memoRecording
ios/Scripts/package.sh
ios/Scripts/verify.sh build/ios-work/release/OpenBot-0.10.1-iPhone-unsigned.ipa
```

- The Node harness provides a temporary loopback fixture for the five protocols, including stream decoding, model lists and rejected redirects. `--all` includes the Swift suite. `OPENBOT_IOS_APPLE=1` opts into a real request to the Mac’s on-device model. Node is only a test tool.
- The browser check runs production scripts on local WebKit pages. It checks visibility, movement, changed fields and lack of submission without contacting a website.
- The offline model check imports a private copy of the bundled weights and exercises a file assignment between two local bots. To test another compatible model, run `ios/Scripts/test-offline-model.sh --check-import /path/to/model.gguf SHA256` with that file's verified digest. The check expects an English answer to a short factual question.
- The native proxy check uses the Go library, Swift callers and synthetic sign-in callbacks. The public model option also contacts provider catalogs without keys. These checks do not validate paid inference or the entitlements of an actual account.
- The optional-model check downloads 1.12 GB into a temporary directory. It checks cancellation, live progress, digest verification across launches, inference and deletion. The speech check renders a voice memo with an installed system voice and validates its audio without opening the microphone.
- The offline check verifies real Qwen generation, streaming, cancellation, input limits, link selection and a two-bot task.
- Run `ios/Scripts/test-simulator.sh` for an isolated iPhone 17 Pro. It creates a new simulator, runs the UI suite serially, writes an `.xcresult` under `build/ios-work/` and removes that simulator on exit. Add `--live-web --system-tools` to include public websites and system app actions. Add `--prepared` to reuse previously prepared dependencies.
- To isolate a simulator check, add `--only=OpenBotUITests/testPrivateConversation` or a suite such as `--only=DelegationUITests`. Repeat the option to select several cases. Keep `--live-web` or `--system-tools` for checks that require them. The test plan runs against the app built at the start of that command.
- For an Apple silicon simulator, install CMake 3.28 or newer, then run `ios/Scripts/prepare-model.sh --simulator` and `ios/Scripts/prepare-proxy.sh`. Run the OpenBot scheme tests with ⌘U on an iPhone 17 Pro simulator. Use a disposable simulator for integration tests.
- UI tests use isolated workspaces. Most interaction tests use deterministic replies. The offline and live research checks identify when they use real models. An Apple Intelligence test skips if the system model is unavailable. The activity test publishes real ActivityKit state and checks both intent handlers with synthetic input.
- When using `xcodebuild test`, `TEST_RUNNER_OPENBOT_LIVE_WEB=1` enables public website and catalog checks. Use `TEST_RUNNER_OPENBOT_CALENDAR=1` only on a disposable simulator with Calendar and Reminders access granted to the app. `TEST_RUNNER_OPENBOT_ALARM=1` opts into scheduling and canceling test alarms there. Use a paired device for audio routing, speech, Lock Screen authentication, provider consent and device-specific model availability.
- The packaging script prepares the dependencies and checks both arm64 iPhone binaries, runtime and model digests, licenses, provider bridge, extension metadata and system usage descriptions. It removes debug maps from the staged binaries and rejects local build paths, test fixtures and signing materials. Find the unsigned IPA in `build/ios-work/release/`.
