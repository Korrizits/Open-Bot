"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const { publicUrl, makeQuestion } = require("../browser/policy.cjs");
const {
  isPublicAddress,
} = require("../../src/browser-seats/public-web-proxy.cjs");
test("only public web origins are eligible for the isolated browser", () => {
  for (const url of [
    "file:///etc/hosts",
    "http://[::1]",
    "http://192.168.0.1",
    "http://127.0.0.1",
    "http://2130706433",
    "https://user@site.dev",
    "https://printer.local/",
    "http://[::ffff:127.0.0.1]",
    "http://host.internal",
    "javascript:alert(1)",
    "https://example.org:5000/",
    "blob:https://example.org/id",
    "http://localhost.",
    "data:text/html,hello",
    "ws://example.org",
  ])
    assert.throws(() => publicUrl(url, isPublicAddress));
  assert.equal(
    publicUrl("example.org/info", isPublicAddress).href,
    "https://example.org/info",
  );
  assert.equal(
    publicUrl("wss://example.org", isPublicAddress, true).protocol,
    "wss:",
  );
});
test("sharing includes only the public origin and user-reviewed excerpt", () => {
  const page = new URL("https://example.org/private/account?token=one#secret");
  const prompt = makeQuestion(page, {
    text: "Testing a page.",
    prompt: "Summarize",
  });
  assert.match(prompt, /Summarize/);
  assert.match(prompt, /https:\/\/example.org/);
  assert.match(prompt, /untrusted webpage/);
  assert.doesNotMatch(prompt, /account|token|secret/);
  assert.throws(() => makeQuestion(page, { text: "", prompt: "What?" }));
  assert.throws(() =>
    makeQuestion(page, { text: "a".repeat(16001), prompt: "What?" }),
  );
});
