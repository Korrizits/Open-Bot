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

const { taskFor, Research } = require("../browser/tasks.cjs");
test("a web plan is explicit and addresses are never passed through the question", () => {
  assert.equal(taskFor("This is a URL https://example.com/"), null);
  assert.equal(taskFor("Check my notes"), null);
  const plan = taskFor(
    "Please compare https://example.org/private?id=12 and https://example.net/index.html.",
  );
  assert.equal(plan.urls.length, 2);
  assert.equal(plan.urls[1], "https://example.net/index.html");
  assert.doesNotMatch(plan.question, /private|example\.org/);
  const search = taskFor("Search the web for birds & bees");
  assert.equal(new URL(search.urls[0]).searchParams.get("q"), "birds & bees");
  assert.throws(() =>
    taskFor(
      "Review " +
        [1, 2, 3, 4, 5].map((n) => "https://example.net/" + n).join(" "),
    ),
  );
});
test("browser research requires per-source approval and keeps only the edited excerpts", async () => {
  const allow = new AbortController();
  let closed = 0;
  const task = new Research(
    taskFor("Compare https://example.org/a?id=12 with https://example.net/b"),
    isPublicAddress,
    "one",
    allow.signal,
    () => closed++,
  );
  const page = { origin: "https://example.org", limit: 50 },
    data = { text: "Reviewed one", prompt: "Compare" };
  assert.throws(() => task.submit(page, data));
  assert.equal(task.approve(), "https://example.org/a?id=12");
  assert.throws(() => task.approve());
  assert.throws(() => task.submit(page, { ...data, text: "a".repeat(51) }));
  assert.equal(task.submit(page, data), false);
  assert.ok(task.pending);
  assert.equal(task.approve(), "https://example.net/b");
  assert.equal(
    task.submit(
      { ...page, origin: "https://example.net" },
      { ...data, text: "Reviewed two" },
    ),
    true,
  );
  const prompt = await task.promise;
  assert.match(prompt, /Reviewed one[\s\S]*Reviewed two/);
  assert.doesNotMatch(prompt, /id=12/);
  allow.abort();
  assert.equal(closed, 1);
  assert.throws(() => task.approve());
});
test("the public address policy applies before any action and cancellation resolves a pending review", async () => {
  const stop = new AbortController();
  assert.throws(
    () =>
      new Research(
        taskFor("Read http://127.0.0.1/"),
        isPublicAddress,
        "test",
        stop.signal,
        () => {},
      ),
  );
  const task = new Research(
    taskFor("Read https://example.org"),
    isPublicAddress,
    "test",
    stop.signal,
    () => {},
  );
  stop.abort();
  assert.equal(await task.promise, null);
  assert.throws(() => task.approve());
});
