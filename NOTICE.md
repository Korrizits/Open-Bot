# Notices and trademarks

Open Bot is an independent community project. It is not affiliated with, endorsed by, or supported by xAI, OpenAI, Anthropic, Google, or Moonshot AI.

## Desktop 0.3.0 and iPhone 0.5.0

Open Bot's public desktop packages contain the independent shell and setup code. With the user's approval, setup reads a verified local copy of the Grok Bot 1.16.0 interface or retrieves the reviewed distribution directly from the vendor. Keep any extracted assets, cached interfaces and private builds on your computer. The source license grants no right to redistribute the vendor application or interface. Refer to the vendor's [terms](https://cursor.com/terms-of-service) and [privacy policy](https://cursor.com/privacy). The SwiftUI phone application uses its own layout, source and resources. Apple, iPhone, macOS, Apple Intelligence and Dynamic Island are marks of Apple Inc.

The iPhone package includes unmodified [Qwen2.5-0.5B-Instruct Q4_K_M](https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF) weights (Apache 2.0) and [llama.cpp b13791](https://github.com/ggml-org/llama.cpp/releases/tag/b13791) (MIT). The optional [Qwen2.5-1.5B-Instruct Q4_K_M](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/tree/91cad51170dc346986eccefdc2dd33a9da36ead9) weights (Apache 2.0) are downloaded separately. Read the [model and runtime licenses](ios/OpenBot/ModelLicenses.txt) in the app under Settings or in this repository. Neither the model nor the runtime is committed to Git.

Open Bot for iPhone statically links the translation SDK from [CLIProxyAPI v8.1.40](https://github.com/router-for-me/CLIProxyAPI/tree/v8.1.40) and a native sign-in helper. The [Go module](ios/Proxy/go.mod) pins its dependencies. The [build script](ios/Scripts/prepare-proxy.sh) collects the Go license and the notices of the linked modules in `ProxyLicenses.txt`. Open the CLIProxyAPI and Go entry in Settings to read them on the phone.

The desktop runtime ships with Electron and Chromium license notices. The Office adapters use yauzl, yazl and buffer-crc32, along with pend, saxes and xmlchars. Package licenses and attribution are included in the app archive and [saxes notice](desktop/office/LICENSE-saxes). The Windows PDF reader includes [PDF.js](https://github.com/mozilla/pdf.js) and its Apache 2.0 license, plus the CMap notices. The Windows installer uses [NSIS](https://nsis.sourceforge.io/License). The CLIProxyAPI preset connects to a user-configured service. The standalone desktop and phone apps contain no proxy service binary.

## Earlier Windows edition - 0.1.11

This repository contains the independently written bridge, browser-seat, launcher, installer, and test implementation plus a compatibility patcher. The patcher necessarily includes narrowly scoped compiled-text anchors and replacements for the one supported Grok Bot build; it does **not** contain or redistribute the Grok Bot application, a vendor bundle, xAI assets, user browser profiles, user conversations, OAuth credentials, API keys, or patched `app.asar` archives. At the user's direction, Setup may download the version-pinned official Grok Bot 0.24.0 installer directly from the vendor host, verify its exact size, SHA-256, metadata, and Authenticode signer, and run it as a separate per-user installation. The vendor installer is never embedded or staged in the Open Bot artifact. That separate installation is governed by the vendor's [terms](https://cursor.com/terms-of-service) and [privacy policy](https://cursor.com/privacy), remains installed if Open Bot Setup is canceled or fails, and is not removed by the Open Bot uninstaller. Open Bot patches only its own fully verified local copy.

"Grok," "Grok Bot," and related marks belong to their respective owner. "OpenAI," "ChatGPT," "Codex," "Claude," "Anthropic," "Google," "Gemini," "Kimi," "Moonshot," and related marks belong to their respective owners. Use of those names describes compatibility only.

The 0.1.11 installer bundles an unmodified Windows release of [CLIProxyAPI](https://github.com/router-for-me/CLIProxyAPI), licensed under the MIT License. Its source and license are available from that project.

The experimental official-computer viewer uses [noVNC 1.7.0](https://github.com/novnc/noVNC), Copyright (C) 2022 The noVNC authors, licensed under the Mozilla Public License 2.0 (MPL-2.0). The packaged client applies local safety hardening to the covered `core/rfb.js` source before serving it. The upstream source and [MPL-2.0 license](https://github.com/novnc/noVNC/blob/v1.7.0/LICENSE.txt) are available from the noVNC project; MPL-2.0 continues to apply to that covered source and its modifications.

The experimental official-computer relay uses [ws 8.23.4](https://github.com/websockets/ws), Copyright (c) 2011 Einar Otto Stangvik, Copyright (c) 2013 Arnout Kazemier and contributors, and Copyright (c) 2016 Luigi Pinca and contributors, licensed under the MIT License. Its source and [license](https://github.com/websockets/ws/blob/8.23.4/LICENSE) are available from that project.

Optional connected-app support uses [Composio Core for TypeScript](https://www.npmjs.com/package/@composio/core) 0.14.0, licensed under the ISC License. Composio is a separate service and is not affiliated with Open Bot. Users supply their own project and are responsible for connected accounts, scopes, service terms, and usage charges.
