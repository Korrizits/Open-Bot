"use strict";
// Real inference from a staged Windows package. No network or personal profile.
const assert = require("node:assert/strict");
const path = require("node:path");
const { generate } = require("../models.cjs");
const helper = path.resolve(
  process.argv[2] || "build/desktop-offline/staged/Offline",
);
async function check() {
  const ask = (content, controller, onText) =>
    generate(
      { protocol: "qwen" },
      {
        helper,
        instructions: "Answer briefly.",
        messages: [{ role: "user", content }],
        signal: controller.signal,
        onText,
      },
    );
  let output = "";
  const response = await ask(
    "What is the capital of France? Just one word.",
    new AbortController(),
    (text) => {
      output = text;
    },
  );
  assert.match(response, /paris/i);
  assert.equal(output, response);
  assert.doesNotMatch(response, /end of text|im_start/);
  const stop = new AbortController();
  let chunks = 0;
  await assert.rejects(
    ask("List the months of the year.", stop, () => {
      chunks++;
      stop.abort();
    }),
    { name: "AbortError" },
  );
  assert.equal(chunks, 1);
  const again = await ask(
    "What is 7 plus 4? Reply in digits only.",
    new AbortController(),
    () => {},
  );
  assert.match(again, /11/);
  console.log("Offline Qwen answered, streamed, stopped and recovered.");
}
check().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
