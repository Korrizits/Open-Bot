# Product

<!-- impeccable:product-schema 1 -->

## Platform

Apple Silicon Macs, Windows x64 and iPhones. The 0.3.0 desktop packages share an Electron shell and the phone uses SwiftUI. The 0.1.11 Windows bridge remains a separate source and distribution path.

## Users

People who want several assistants with different roles or models, a private workspace on each device and control over when information leaves it.

## Product purpose

Help someone finish a task in a chat. A useful first session is a local answer on Mac or iPhone, a successful model connection on Windows, or an offline phone tool completing a real task. Longer workflows can use a team of bots, reusable instructions and a saved routine.

## Operating context

A user may have no credentials, internet connection or desktop. Local features should explain their own availability. When the user chooses a provider, the recipient should be evident before a request. A bot must report failures accurately and offer a way to recover.

## Capabilities and constraints

- Verify the desktop interface against reviewed version and digest pins. Keep imported vendor files, local databases and user credentials out of public releases.
- Preserve the selected model for a turn. Ask for review before sharing a handoff or browser excerpt. Make it possible to stop the work.
- Keep the iPhone usable without a server. Leave external endpoints, extra permissions and background dictation optional. Keep message content out of Live Activities.
- Desktop scheduling requires the app to be open. On iPhone, use notification reminders and a user-reviewed send.
- Keep the older Windows bridge, integrations, local worker and experimental vendor-computer settings separate from the standalone app. The historical runtime pin is 0.24.0.

## Interaction and accessibility

Use Open Bot branding. Keep the chat readable and the composer reachable. Preserve keyboard controls, visible focus, system appearance, clear labels, Dynamic Type and accessible actions. Show the person using the app what happened, which model received their data and what they can do next.

## Evidence

Use reproducible tests, verified packages and actual device or simulator observations. Distinguish test fixtures from live model responses and identify any capabilities that need physical-device or provider verification.
