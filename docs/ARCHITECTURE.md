# Architecture

## Desktop and iPhone 0.9.0

The [desktop shell](../desktop/main.cjs) loads a locally verified interface, routes its events to a local coordinator and stores state in SQLite. The app enforces per-turn destinations, stages attachments and keeps API keys behind a separate settings window. Each chat uses an isolated Chromium context. Temporary sessions clear on close. Saved sessions retain site data in a dedicated partition until the user clears it or deletes the chat. Only reviewed page excerpts are added to the prompt. The desktop scheduler runs in that app process. A reviewed handoff waits if the receiving bot is busy. The coordinator rejects circular waits and rechecks the destination before sharing the task.

The [iPhone project](../ios) combines a Swift core, SwiftUI, Apple system frameworks and an ActivityKit extension. The extension controls the current session. The phone has its own workspace, independent of desktop and usable in airplane mode.

- [Workshop](../ios/Core/Workshop.swift) owns the workspace and running turns. [BotTeam](../ios/Core/BotTeam.swift) freezes the eligible roster and model destinations for a turn. [BotTeamRun](../ios/Core/BotTeamRun.swift) mirrors questions and replies across private chats and passes the result back to the original speaker.
- Local requests go to Foundation Models or [bundled Qwen](../ios/Core/BundledModel.swift). [CLIProxyAPI](../ios/Proxy) is a statically linked Go library for sign-in and request translation. Swift adds credentials at the selected destination. Sign-in uses a temporary loopback callback. Inference requires no listening process.
- [Photo input](../ios/Core/MessagePhoto.swift) runs only after an explicit one-message choice in a private chat. Swift appends freshly encoded image parts to the current user message after text translation. This keeps image bytes out of the Go sign-in helper, automatic history and bot delegation.
- [WebKit](../ios/OpenBot/WebBrowser.swift) renders websites in an ephemeral or chat-specific store. [BotNavigator](../ios/OpenBot/BotNavigator.swift) lets an on-device model choose among links on the current page. Taking over cancels that run. [WebPageContents](../ios/OpenBot/WebPageContents.swift) extracts visible text and table data in an isolated content world. [WebTable](../ios/Core/WebTable.swift) normalizes headings, keeps them next to values for retrieval and escapes exported spreadsheet cells. Extracted sources enter a turn separately from web session storage.
- [Threads](../ios/Core/Threads.swift) filter history and route drafts by parent message. The [mailbox](../ios/Core/BotMailbox.swift) coordinates busy bots in memory, rejects circular waits and retains the current turn’s cancellation boundary.
- [Optional model downloads](../ios/Core/OfflineWeights.swift) use a separate ephemeral network session. [Voice memos](../ios/Core/MemoRecording.swift) render a completed reply to a bounded in-memory WAV when requested. Only the transcript and its presentation choice persist in the workspace.
- The app uses iOS permissions and editors for phone actions. Local routines run in the foreground or during a system-granted background refresh. A shared workspace and saved schedule cursor prevent duplicate runs. The ActivityKit extension cannot schedule model work.

## Windows 0.1.11

Open Bot is a patched desktop shell around a reviewed local control plane. The vendor application is copied only from an exact verified Grok Bot 0.24.0 tree; the public repository and release wrapper contain no vendor binary.

```mermaid
flowchart TD
  Desktop["Desktop renderer"] --> Gateway["Authenticated loopback gateway"]
  Gateway --> Bridge["Open Bot bridge"]
  Bridge --> ModelProxy["CLIProxyAPI sidecar"]
  ModelProxy --> AI["Selected provider or loopback model"]
  Bridge --> SeatManager["Private seat manager"]
  SeatManager --> Chrome["Isolated Chromium profiles"]
  Bridge -. explicit opt-in .-> Helper["Official-computer helper"]
  Helper --> Cloud["Vendor account and shared cloud box"]
```

## Request paths

1. The renderer sends an authenticated request to the loopback gateway.
2. The bridge captures the coworker identity and selected settings.
3. Model requests go only to the selected route. Unknown or failed routes stop; they do not fall back.
4. Tool events return through the bridge and are checked against the active computer provider, control lease, approval policy, and current seat.

## Computer providers

**Private** is the default. Each coworker receives a persistent, isolated browser profile. Page traffic crosses a per-seat authenticated proxy with DNS and address-class filtering. Browser state survives restarts; profiles are not shared across coworkers.

**Vendor cloud** is experimental and separate. It requires its own Cursor sign-in, an explicit billing/telemetry acknowledgement, and a deliberate mode change. Action approvals bind the displayed frame and action; takeover pauses agent input. Provider-scoped Always allow bypasses only the prompt, not session, generation, deadline, stale-frame, or takeover checks.

## Local state

Runtime state lives under the current user's Local AppData, separate from the installation. It includes conversations, provider configuration, schedules, browser profiles, and encrypted official-computer state. Uninstall can preserve this data for upgrades or remove it for a fresh start.

## Trust boundaries

- All product listeners bind to loopback and require generated credentials.
- Helper processes receive only the minimum state and capability needed for their role.
- Private browsing blocks local-network and metadata targets at the application proxy boundary.
- Provider services still receive prompts and may apply their own retention, telemetry, terms, and billing.
- Browser containment is application-layer hardening, not a Windows network namespace or firewall guarantee.

For the full boundary and reporting process, read [Security](../SECURITY.md).
