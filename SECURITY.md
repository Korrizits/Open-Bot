# Security policy

## Supported release

Report the affected version, platform and setup path. The latest release uses the exact desktop pins recorded in [compatibility.cjs](desktop/compatibility.cjs). The older Windows workflow has separate runtime and installer manifests.

## Reporting a vulnerability

Please use GitHub's private vulnerability reporting for this repository. Do not open a public issue containing credentials, browser data, private conversations, or a working exploit.

## Security boundaries

### Desktop 0.3.0 and iPhone 0.5.0

The public desktop shells include an isolated first-run window. Download size and digest, archive digest, renderer digest and version are pinned per platform in [compatibility.cjs](desktop/compatibility.cjs). Mac imports require the reviewed application signature. Windows imports read a specific, verified installer payload or a matching archive. Setup does not execute the installer. The cache is checked on launch. Keep the local cache, private builds, user data, device profiles and signing material out of public packages.

The desktop renderer, model settings, voice and browser controls run in separate sandboxed contexts. Browser pages have no app preload or model IPC. The public web proxy restricts destinations. Model calls originate in the main process and reject redirects. A saved key is bound to the provider endpoint and format. External content can contain misleading instructions. Review the excerpt and destination before sending it. Desktop routines can contact providers without a fresh confirmation while Open Bot is running.

The iPhone app starts with no external model selected. The build verifies SHA-256 digests for Qwen and llama.cpp. The CLIProxyAPI bridge is linked into the app and prepares provider requests on the phone. OpenAI and OpenRouter authorization use short-lived loopback callbacks and PKCE. The app keeps credentials in device-only Keychain records. Model connections use HTTPS or loopback and reject redirects. A chosen proxy can relay requests off the device.

The optional model uses a pinned source, byte limit and SHA-256 digest. The phone verifies the download before replacing an installed model and again on first use in a new process. Attachments cannot supply model weights.

WebKit sessions are ephemeral by default. Opting into storage enables a per-chat store. Website text and model output are untrusted. Navigation uses observed links and website search controls with limits on page count and destinations. Take over for sign-in and check excerpts from signed-in sessions before sharing. PDF reading checks the requested address, response type and size before using PDFKit. Removing cookies leaves saved reading copies and messages in place. Bot handoffs use a fixed roster and bounded recursion. Review the destination list for online turns. See the [phone guide](ios/README.md) for permissions, data removal and signing.

Unsigned Windows and iPhone packages and ad hoc Mac builds lack verified publisher identity. Verify the source, compare release digests and follow platform signing requirements. A checksum alone cannot establish who built a package.

### Earlier Windows edition · 0.1.11


- Private browser seats remain the default. Model requests use exactly the provider selected by the Windows user through CLIProxyAPI, their optional direct OpenAI API key, or a configured loopback-only OpenAI-compatible server, and fail closed instead of falling back to a different provider.
- CLIProxy connections are limited to the reviewed OpenAI Codex, Anthropic Claude, Google Antigravity, Moonshot Kimi, xAI, and Google Vertex flows exposed by the pinned CLIProxyAPI build. Authorization links are validated against exact HTTPS provider origins before the renderer can open them. Vertex imports require a service-account JSON shape, use a private bounded temporary file, and delete that upload after the local importer finishes.
- All local bridge services bind to loopback. Their control and data endpoints require fresh, installer-generated random credentials, and the live-view identity check uses a nonce-bound proof.
- Local model endpoints must be literal `http://127.0.0.1:<port>` URLs. Discovery rejects credentials, queries, fragments, redirects, other hosts, non-HTTP schemes, unsupported paths, and Open Bot internal service ports; it also enforces a timeout, streaming response-size cap, bounded model count, and strict model IDs. Optional local API keys are protected with current-user Windows DPAPI and omitted from public status and logs. This constrains Open Bot's connection, not what a separately installed local server may do with a request.
- Every browser seat uses a separate persistent profile and an authenticated per-seat proxy. The proxy resolves all destination addresses, rejects the whole destination if any answer is local, private, link-local, or reserved, and connects to a checked public address without resolving it again.
- Browser-originated HTTP(S) and WebSocket traffic can reach publicly routed destinations; the proxy rejects loopback, private, link-local, reserved, and cloud-metadata address ranges.
- Only non-mutating viewing, scrolling, pointer movement, focus, and waiting run automatically by default. Agent-driven navigation, typing, clicks, drags, key activation, controls, sensitive data entry, submissions, and unknown or consequential actions require an exact one-use decision from a trusted approval surface. Private-browser decisions are bound to the seat, origin, action, live DOM context, and navigation epoch.
- **Take control** acquires an exclusive backend lease, cancels pending bot action approval, and blocks new bot input until release or expiry. It sends direct user actions through the seat's virtual input without moving the physical mouse or typing into another application.
- Page WebRTC APIs, non-proxied WebRTC UDP, Chromium QUIC, page clipboard access, permission prompts, and automatic downloads are disabled. This blocks common browser APIs from bypassing the public-web proxy or action boundary.
- Browser and bridge diagnostics retain at most a public URL origin and redact credential-shaped values; tab snapshots retain only each public origin and path, never URL credentials, queries, or fragments.
- Login, CAPTCHA, purchases, deletion, credentials, external sends, and other user-judgment boundaries are not bypassed.
- Connected apps are optional and use a user-supplied Composio project key protected with current-user Windows DPAPI. Open Bot creates a sandbox-disabled Tool Router session with automatic local-file transfer disabled. Bots receive only bounded search and exact-execution tools. Read-like actions may run automatically; non-destructive writes require a current-message direct-request attestation; destructive delete, remove, revoke, cancel, archive, disable, and deactivate actions are blocked. The write attestation is model-enforced, not a trusted approval surface, so grant only the scopes you need.
- Before any vendor files are copied or executed by the Open Bot patch step, Setup verifies every file in the supported Grok Bot 0.24.0 tree against the reviewed 657-file manifest and checks the signed executable identity. Unknown, incomplete, modified, extra-file, and reparse-point trees are rejected.
- The public build contains no vendor application binary, user data, credentials, screenshots, or signed-in browser profile. If authorized, Setup downloads the official 124,035,544-byte Grok Bot 0.24.0 installer from its version-pinned `downloads.cursor.com` URL and independently rechecks SHA-256 `CA83A45EE489371D18D919B17FA49C547F9E9229B8CB0A2406B8E708D59DFF7D`, version metadata, signature validity, signer subject, issuer, and artifact leaf thumbprint before execution.
- Silent Setup requires `/BOOTSTRAPGROKBOT=1` before it may download or run the separate vendor installer. After exact-tree discovery fails, any registered or default-path per-user Grok Bot tree blocks bootstrap so Setup cannot silently repair, overwrite, update, or downgrade it. A system-wide older tree can coexist with a fresh exact per-user 0.24.0 installation.
- The separate vendor install is not part of the Open Bot rollback boundary. If the outer setup is canceled or fails after vendor installation, Grok Bot remains installed; the Open Bot uninstaller does not remove it.

The public-web proxy limits browser-originated network access; it is an application-layer control, not an OS firewall or network namespace. It is not a content filter and does not make public websites trustworthy. Review each requested action and the destination site before approving it.

## Experimental vendor cloud computer

The official cloud-computer add-on is opt-in, never an automatic fallback, and requires a fresh direct Cursor PKCE web sign-in plus an explicit warning acknowledgement. It does not read or import a Grok Bot or Cursor desktop profile or saved sign-in. It reconnects to one persistent account box shared by every employee in the app. It is not a separate security boundary or VM per employee.

The selected AI provider remains the local chat and planning route. A separate helper process receives neither model-provider credentials nor conversation history. Its environment is allowlisted, and its vendor API policy is limited to exact authentication, access-check, and provisioning endpoints. Its RFB relay accepts only the public primary-display endpoint returned by provisioning, rejects private or reserved address answers, and pins the checked address. It serves a pinned local noVNC client instead of vendor-hosted viewer JavaScript and decodes only the provisioning response's primary VNC URL and network token; gateway, exec-daemon, and fork-display credentials are not retained. Vendor OAuth credentials are stored separately with current-user Windows DPAPI. Provisioning credentials stay in helper memory and are discarded when the view closes.

The main coordinator does not route chat or planning inference to the vendor. That local property does not attest the remote computer: the vendor-managed box may run its own inference, telemetry, transcript, credential-renewal, or other background services. Zero vendor inference, telemetry, or charges cannot be guaranteed. Provisioning and use may consume included allowance, banked credits, or on-demand usage, so billing is possible.

Remote frames and input are untrusted. The helper bounds response sizes, framebuffer dimensions, WebSocket payloads, and clipboard data; rejects redirects, unexpected origins, private addresses, and unsupported RFB routes; and keeps the exclusive takeover lease. In the default ask mode, each mutating vendor action is bound to a one-use chat approval containing the exact trusted frame. Pointer actions require the exact displayed frame at execution. Keyboard actions may accept only a same-generation, tightly bounded caret-width or unchanged-cursor-local pixel delta; every other frame change requires a fresh approval.

The Windows user may separately enable **Always allow computer actions** for the Experimental vendor provider after an explicit warning acknowledgement. This provider-only choice defaults off and is DPAPI-protected. While enabled, it deliberately removes the per-action user-decision boundary for that shared vendor computer, but it does not grant access to Private browser seats or other tools. The helper still captures and rechecks the trusted frame and enforces provider/session generation, takeover, queue, deadline, stale-frame, and uncertain-outcome fences. Starting a new vendor sign-in or signing out clears the choice. These controls reduce local exposure but cannot verify or constrain activity performed by the vendor inside its cloud environment.

Signing out or wiping local state closes the local connection and removes the locally protected vendor credentials. There is no deletion receipt or verified remote deletion. It does not prove that the persistent cloud computer, its data, or server-side sessions were deleted; use the vendor's account controls for remote management and revocation.
