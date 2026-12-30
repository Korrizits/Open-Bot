"use strict";
const path = require("node:path");
const fs = require("node:fs");
const net = require("node:net");
const { spawn } = require("node:child_process");
const { randomUUID, createHash } = require("node:crypto");

const modelHash =
  "74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db";
function promptFor(instructions, messages) {
  if (messages.some((m) => m.images?.length))
    throw Error("Select a vision model to send pictures.");
  function part(role, text) {
    if (typeof text !== "string" || text.includes("\0"))
      throw Error("Qwen requires plain text.");
    return (
      "<|im_start|>" +
      role +
      "\n" +
      text.replaceAll("<|", "< |") +
      "<|im_end|>\n"
    );
  }
  const last = messages.at(-1);
  if (last?.role !== "user") throw Error("Enter a message for Qwen.");
  const system = part("system", instructions);
  const current = part("user", last.content) + "<|im_start|>assistant\n";
  // UTF-8 bytes conservatively bound Qwen's byte-level token count.
  let room = 4096 - 512 - 16 - Buffer.byteLength(system + current);
  if (room < 0)
    throw Error(
      "This request is too long for offline Qwen. Shorten the text or bot instructions.",
    );
  let history = "";
  for (let i = messages.length - 2; i >= 1; i -= 2) {
    const answer = messages[i],
      question = messages[i - 1];
    if (answer.role !== "assistant" || question.role !== "user") break;
    const turn =
      part("user", question.content) + part("assistant", answer.content);
    room -= Buffer.byteLength(turn);
    if (room < 0) break;
    history = turn + history;
  }
  return system + history + current;
}
const marker = " [end of text]";
function cleanReply(text) {
  return text
    .trimEnd()
    .replace(/ \[end of text\]$/, "")
    .trim();
}
async function runOffline(dir, instructions, messages, cancellation, onText) {
  const prompt = promptFor(instructions, messages);
  const signal = AbortSignal.any([cancellation, AbortSignal.timeout(180000)]);
  const unavailable = () =>
    Error(
      "Offline Qwen is unavailable. Reinstall the Windows offline package or choose another model.",
    );
  if (process.platform !== "win32" || !dir) throw unavailable();
  const model = path.join(dir, "qwen.gguf");
  const hash = createHash("sha256");
  try {
    for await (const block of fs.createReadStream(model, { signal }))
      hash.update(block);
  } catch {
    signal.throwIfAborted();
    throw unavailable();
  }
  if (hash.digest("hex") !== modelHash) throw unavailable();
  signal.throwIfAborted();
  // Use a one-shot local pipe. No prompt file, command-line text or TCP port.
  const name = "\\\\.\\pipe\\openbot-" + randomUUID();
  let stream, child;
  const server = net.createServer((socket) => {
    if (stream) return socket.destroy();
    stream = socket;
    server.close();
    socket.on("error", () => {});
    socket.end(prompt);
  });
  try {
    await new Promise((resolve, reject) => {
      server.once("error", reject);
      server.listen(name, resolve);
    });
    signal.throwIfAborted();
    child = spawn(
      path.join(dir, "llama-completion.exe"),
      [
        "-m",
        "qwen.gguf",
        "--offline",
        "-ngl",
        "0",
        "-c",
        "4096",
        "-n",
        "512",
        "-t",
        "4",
        "--no-conversation",
        "--no-display-prompt",
        "--no-escape",
        "--no-context-shift",
        "--simple-io",
        "--color",
        "off",
        "--no-warmup",
        "--log-verbosity",
        "0",
        "--binary-file",
        name,
        "--temp",
        "0",
      ],
      {
        cwd: dir,
        windowsHide: true,
        signal,
        env: { SystemRoot: process.env.SystemRoot },
        stdio: ["ignore", "pipe", "ignore"],
      },
    );
    let output = "";
    const code = await new Promise((resolve, reject) => {
      child.once("error", () => reject(signal.reason || unavailable()));
      child.once("close", resolve);
      child.stdout.setEncoding("utf8");
      child.stdout.on("data", (chunk) => {
        if (signal.aborted) return;
        output += chunk;
        const draft = output.trimEnd().slice(0, -marker.length);
        if (draft) {
          try {
            onText(draft);
          } catch (error) {
            reject(error);
            child.kill();
          }
        }
      });
    });
    signal.throwIfAborted();
    const answer = cleanReply(output);
    if (code !== 0 || !stream || !answer) throw unavailable();
    onText(answer);
    return answer;
  } finally {
    if (child && child.exitCode === null && !child.killed) child.kill();
    stream?.destroy();
    if (server.listening) server.close();
  }
}
module.exports = { promptFor, cleanReply, runOffline };
