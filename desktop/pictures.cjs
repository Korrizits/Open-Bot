"use strict";
const { randomUUID } = require("node:crypto");
const { generateImage } = require("./models.cjs");
const { mime } = require("./files.cjs");
const { string } = require("./store.cjs");
function imagePrompt(text) {
  const match =
    /^(?:\/image(?=\s|$)|(?:please\s+)?(?:generate|draw|make|create)\s+(?:me\s+)?(?:an?\s+)?(?:image|illustration|picture|photo)(?:\s+of\b|:))\s*([\s\S]*)$/i.exec(
      text.trim(),
    );
  if (!match) return null;
  if (!match[1].length || match[1].length > 4000)
    throw Error("Add an image description of up to 4,000 characters.");
  return match[1];
}
function validRoute(a, b) {
  return (
    a.id === b.id &&
    a.imageModel === b.imageModel &&
    a.base === b.base &&
    a.key === b.key &&
    a.protocol === b.protocol
  );
}
async function createPicture({
  store,
  files,
  id,
  connection,
  prompt,
  confirm,
  signal,
  generate = generateImage,
}) {
  if (!connection.imageModel || !confirm || !files)
    throw Error(
      "Set an image model on a Chat Completions or Responses connection in Models.",
    );
  const current = () =>
    store.get("selected") === id &&
    validRoute(connection, store.connection(id));
  const requireCurrent = () => {
    signal.throwIfAborted();
    if (!current())
      throw Error("The active bot or image connection changed. Ask again.");
  };
  requireCurrent();
  const allowed = await confirm({
    model: connection.imageModel,
    host: new URL(connection.base).host,
    description: string(prompt, 4000),
    signal,
  });
  if (!allowed) throw Error("Image request canceled. No description was sent.");
  requireCurrent();
  // Only the reviewed description reaches the image endpoint. Replies, earlier
  // images, user profile, instructions and memories are deliberately omitted.
  const data = await generate(connection, prompt, signal);
  signal.throwIfAborted();
  const extension = {
    "image/png": "png",
    "image/jpeg": "jpg",
    "image/webp": "webp",
  }[mime(data)];
  if (!extension || data.length > 8 * 1024 * 1024)
    throw Error("The provider must return a PNG, JPEG or WebP under 8 MB.");
  const name = "Image-" + randomUUID().slice(0, 8) + "." + extension;
  const file = files.stage(name, data);
  if (!file.ok) throw Error("The image could not be saved.");
  return {
    attachmentPaths: [file.path],
    attachmentNames: [name],
    attachmentSizes: [data.length],
    batchId: randomUUID(),
  };
}
module.exports = { imagePrompt, createPicture };
