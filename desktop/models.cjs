"use strict";
const { spawn } = require("node:child_process");
const { createInterface } = require("node:readline");
const { readFileSync } = require("node:fs");

const presets = {
  openai: ["OpenAI", "https://api.openai.com/v1", "responses"],
  xai: ["xAI", "https://api.x.ai/v1", "chat"],
  anthropic: ["Anthropic", "https://api.anthropic.com/v1", "messages"],
  google: [
    "Google Gemini",
    "https://generativelanguage.googleapis.com/v1beta/openai",
    "chat",
  ],
  openrouter: ["OpenRouter", "https://openrouter.ai/api/v1", "chat"],
  kimi: ["Kimi", "https://api.moonshot.ai/v1", "chat"],
  deepseek: ["DeepSeek", "https://api.deepseek.com/v1", "chat"],
  cliproxy: ["CLIProxyAPI", "http://127.0.0.1:8317/v1", "chat"],
  ollama: ["Ollama", "http://127.0.0.1:11434", "ollama"],
  lmstudio: ["LM Studio", "http://127.0.0.1:1234/v1", "chat"],
  custom: ["Custom endpoint", "", "chat"],
};
const local = {
  id: "apple",
  name: "Apple Intelligence",
  model: "On-device",
  protocol: "apple",
};
function clean(value, limit = 180) {
  if (
    typeof value !== "string" ||
    !value.trim() ||
    value.length > limit ||
    /[\u0000-\u001F\u007F]/.test(value)
  )
    throw Error("Check the model, name and server address.");
  return value.trim();
}
function validate(input, listing = false) {
  const protocol = input.protocol;
  if (!["chat", "messages", "responses", "ollama"].includes(protocol))
    throw Error("Choose a supported API format.");
  let url;
  try {
    url = new URL(clean(input.base, 2048));
  } catch {
    throw Error("Enter the provider’s API base URL.");
  }
  const loopback = ["127.0.0.1", "[::1]", "localhost"].includes(url.hostname);
  if (
    url.username ||
    url.password ||
    url.search ||
    url.hash ||
    !(url.protocol === "https:" || (loopback && url.protocol === "http:"))
  )
    throw Error(
      "Use HTTPS or a loopback HTTP server without credentials, query or fragment.",
    );
  const suffix =
    protocol === "ollama"
      ? /\/api(?:\/(?:chat|tags))?$/
      : /\/(chat\/completions|messages|responses)$/;
  const base = url.href.replace(/\/+$/, "").replace(suffix, "");
  const model = listing ? "" : clean(input.model, 300);
  return {
    protocol,
    base,
    model,
    name: listing ? "" : clean(input.name || model, 300),
    stream: input.stream !== false,
    images: !!input.images,
    ...(!listing &&
    ["chat", "responses"].includes(protocol) &&
    input.imageModel?.trim()
      ? { imageModel: clean(input.imageModel, 300) }
      : {}),
  };
}
function headers(c) {
  const h = { "Content-Type": "application/json" };
  if (c.protocol === "messages") {
    h["anthropic-version"] = "2023-06-01";
    if (c.key) h["x-api-key"] = c.key;
  } else if (c.key) h.Authorization = "Bearer " + c.key;
  return h;
}

async function request(c, route, signal, data) {
  let res;
  try {
    res = await fetch(c.base + route, {
      headers: headers(c),
      redirect: "error",
      method: data ? "POST" : "GET",
      body: data ? JSON.stringify(data) : undefined,
      signal,
    });
  } catch (e) {
    if (signal.aborted) throw signal.reason;
    throw Error(
      "Cannot reach " +
        new URL(c.base).host +
        ". Check the server, URL and certificate.",
    );
  }
  if (!res.ok) {
    await res.body?.cancel();
    const reasons = {
      400: "Check the model ID, format and input size.",
      401: "Check your API key.",
      403: "Your account cannot access this model.",
      404: "Check the base URL and model ID.",
      429: "Rate limit or quota reached. Try again later.",
    };
    throw Error(
      "Provider returned " +
        res.status +
        ". " +
        (reasons[res.status] || "Check your provider settings."),
    );
  }
  return res;
}
async function* chunks(res) {
  let total = 0;
  const decoder = new TextDecoder();
  for await (const b of res.body) {
    total += b.byteLength;
    if (total > 16 * 1024 * 1024)
      throw Error("Provider response exceeded 16 MB.");
    yield decoder.decode(b, { stream: true });
  }
  yield decoder.decode();
}
async function json(res) {
  let text = "";
  for await (const chunk of chunks(res)) text += chunk;
  return parse(text);
}
function parse(s) {
  try {
    return JSON.parse(s);
  } catch {
    throw Error("Invalid provider response. Check the API format.");
  }
}
async function listModels(c) {
  const route = c.protocol === "ollama" ? "/api/tags" : "/models";
  const res = await request(c, route, AbortSignal.timeout(20000));
  const payload = await json(res);
  const rows = Array.isArray(payload)
    ? payload
    : (payload?.data ?? payload?.models);
  const ids = (Array.isArray(rows) ? rows : [])
    .map((x) => (typeof x === "string" ? x : (x?.id ?? x?.name ?? x?.model)))
    .filter(
      (x) =>
        typeof x === "string" &&
        x.length <= 300 &&
        x.trim() &&
        !/[\u0000-\u001F\u007F]/.test(x),
    )
    .map((x) => x.trim());
  if (!ids.length)
    throw Error("No models listed. You can type the exact model ID.");
  return [...new Set(ids)].sort().slice(0, 4000);
}
async function* events(res, streaming = true) {
  const type = (res.headers.get("content-type") || "")
    .split(";")[0]
    .trim()
    .toLowerCase();
  if (
    type === "application/json" ||
    type.endsWith("+json") ||
    (!streaming && type !== "text/event-stream" && !type.includes("ndjson"))
  ) {
    yield await json(res);
    return;
  }
  let buffer = "",
    data = [];
  // A provider can split a UTF-8 character or a CRLF across network reads.
  async function* lines() {
    for await (const s of chunks(res)) {
      buffer += s;
      const parts = buffer.split("\n");
      buffer = parts.pop();
      yield* parts;
    }
    yield buffer;
    yield "";
  }
  for await (let line of lines()) {
    line = line.replace(/\r$/, "");
    if (line.startsWith("data:")) data.push(line.slice(5).trimStart());
    else if (!line && data.length) {
      const s = data.join("\n");
      data = [];
      if (s.trim() === "[DONE]") return;
      if (s.trim()) yield parse(s);
    } else if (line.trimStart().startsWith("{")) yield parse(line);
  }
}
function extract(o) {
  if (!o || typeof o !== "object" || Array.isArray(o))
    throw Error("Invalid provider response. Check the API format.");
  if (
    o.error ||
    o.status === "failed" ||
    ["response.failed", "error"].includes(o.type)
  )
    throw Error(
      "The provider could not complete the response. Check model access and input size.",
    );
  const choice = o.choices?.[0];
  if (choice?.finish_reason === "content_filter")
    throw Error("The model declined this request.");
  if (
    o.type === "response.output_text.delta" ||
    o.type === "response.refusal.delta"
  )
    return o.delta;
  if (o.type === "content_block_delta") return o.delta?.text;
  if (o.type === "content_block_start") return o.content_block?.text;
  const item = choice?.delta ?? choice?.message;
  const content =
    item?.content ??
    item?.refusal ??
    o.content ??
    o.output_text ??
    (Array.isArray(o.output)
      ? o.output.flatMap((x) => x?.content ?? [])
      : undefined);
  return Array.isArray(content)
    ? content.map((p) => p?.text || p?.refusal || "").join("")
    : content;
}
function formatMessage(c, m) {
  const role = m.role;
  if (!m.images?.length) return { role, content: m.content };
  if (!c.images)
    throw Error(
      "Enable images for a vision model in Models before sending pictures.",
    );
  if (c.protocol === "ollama")
    return {
      role,
      content: m.content,
      images: m.images.map(({ path }) => readFileSync(path).toString("base64")),
    };
  const responses = c.protocol === "responses";
  const content = m.content
    ? [{ type: responses ? "input_text" : "text", text: m.content }]
    : [];
  for (const image of m.images) {
    const data = readFileSync(image.path).toString("base64");
    const url = "data:" + image.mime + ";base64," + data;
    content.push(
      c.protocol === "messages"
        ? {
            type: "image",
            source: { type: "base64", media_type: image.mime, data },
          }
        : responses
          ? { type: "input_image", image_url: url }
          : { type: "image_url", image_url: { url } },
    );
  }
  return { role, content };
}
let localQueue = Promise.resolve();
async function generate(c, { instructions, messages, signal, onText, helper }) {
  signal.throwIfAborted();
  if (c.protocol === "apple") {
    const turn = localQueue.then(() => {
      signal.throwIfAborted();
      return onDevice(helper, instructions, messages, signal, onText);
    });
    localQueue = turn.catch(() => {});
    return turn;
  }
  const input = messages.map((m) => formatMessage(c, m));
  const data = { model: c.model, stream: c.stream !== false };
  const ollama = c.protocol === "ollama";
  let route = ollama ? "/api/chat" : "/chat/completions";
  if (c.protocol === "messages") {
    route = "/messages";
    Object.assign(data, {
      system: instructions,
      max_tokens: 8192,
      messages: input,
    });
  } else if (c.protocol === "responses") {
    route = "/responses";
    Object.assign(data, { instructions, input, store: false });
  } else data.messages = [{ role: "system", content: instructions }, ...input];
  const res = await request(c, route, signal, data);
  let text = "";
  for await (const event of events(res, data.stream)) {
    let part = extract(event);
    if (ollama) part = event.message?.content;
    const finalResponse = [
      "response.completed",
      "response.incomplete",
    ].includes(event.type);
    if (finalResponse && !text && event.response)
      part = extract(event.response);
    if (typeof part === "string" && part) {
      text += part;
      if (text.length > 1000000)
        throw Error("Reply exceeded the display limit.");
      onText(text);
    }
    if (
      event.type === "response.incomplete" ||
      event.status === "incomplete" ||
      event.choices?.[0]?.finish_reason === "length" ||
      (ollama && event.done_reason === "length") ||
      (event.stop_reason ?? event.delta?.stop_reason) === "max_tokens"
    )
      throw Error(
        "The provider stopped before finishing. Ask for a shorter reply.",
      );
    if (
      finalResponse ||
      event.type === "message_stop" ||
      (ollama && event.done)
    )
      break;
  }
  if (!text.trim())
    throw Error(
      "The provider returned no text. Check the API format or turn streaming off.",
    );
  return text;
}
async function onDevice(helper, instructions, messages, signal, onText) {
  if (messages.some((m) => m.images?.length))
    throw Error("Select a vision model to send pictures.");
  const last = messages.at(-1).content;
  const budget = 6900 - last.length - instructions.length;
  const context =
    budget <= 0
      ? ""
      : messages
          .slice(0, -1)
          .map((m) => m.role + ": " + m.content)
          .join("\n")
          .slice(-budget);
  const prompt = context
    ? "Previous conversation:\n" + context + "\n\nCurrent request:\n" + last
    : last;
  const child = spawn(helper, [], {
    signal,
    stdio: ["pipe", "pipe", "ignore"],
    env: {},
  });
  const done = new Promise((resolve, reject) => {
    child.once("error", () =>
      reject(
        signal.reason ||
          Error("Apple Intelligence is unavailable. Choose a different model."),
      ),
    );
    child.once("close", (code) =>
      code === 0
        ? resolve()
        : reject(signal.reason || Error("On-device generation stopped.")),
    );
  });
  child.stdin.on("error", () => {});
  child.stdin.end(JSON.stringify({ instructions, prompt }));
  let text = "";
  const output = (async () => {
    for await (const line of createInterface({ input: child.stdout })) {
      const event = parse(line);
      if (event.problem) throw Error(event.problem);
      if (typeof event.text === "string") {
        text = event.text;
        onText(text);
      }
    }
  })();
  try {
    await Promise.all([done, output]);
  } finally {
    if (child.exitCode === null) child.kill();
  }
  if (!text.trim()) throw Error("Apple Intelligence returned an empty reply.");
  return text;
}
async function generateImage(connection, description, signal) {
  if (
    !connection.imageModel ||
    !["chat", "responses"].includes(connection.protocol)
  )
    throw Error(
      "Set an image model on this bot’s Chat Completions or Responses connection in Models.",
    );
  const response = await request(connection, "/images/generations", signal, {
    model: connection.imageModel,
    prompt: clean(description, 4000),
    n: 1,
  });
  // Fetching arbitrary response URLs can forward personal data to another host.
  const encoded = (await json(response))?.data?.[0]?.b64_json;
  if (typeof encoded !== "string" || encoded.length > 11200000)
    throw Error("This image model must return base64 image data up to 8 MB.");
  return Buffer.from(encoded, "base64");
}
module.exports = {
  generateImage,
  generate,
  validate,
  listModels,
  local,
  presets,
  events,
  extract,
};
