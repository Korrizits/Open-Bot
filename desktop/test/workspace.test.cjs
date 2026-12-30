"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { randomUUID } = require("node:crypto");
const { Store } = require("../store.cjs");
const { Files } = require("../files.cjs");
const { Coordinator } = require("../coordinator.cjs");

// Test double only. Production receives Electron safeStorage from the main process.
const vault = {
  isEncryptionAvailable: () => true,
  encryptString: (s) => Buffer.from([...s].reverse().join("")),
  decryptString: (b) => [...b.toString()].reverse().join(""),
};
function setup(t, infer = async () => "Ready") {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "openbot-test-"));
  const file = path.join(tmp, "test.sqlite");
  const store = new Store(file, vault);
  const attachments = new Files(path.join(tmp, "files"));
  const c = new Coordinator(store, { attachments, infer });
  const id = store.get("selected");
  const prompt = { agentId: id, clientNonce: randomUUID(), prompt: "Hello" };
  t.after(() => {
    c.close();
    store.close();
    fs.rmSync(tmp, { recursive: true, force: true });
  });
  return { store, attachments, c, id, prompt, file };
}
const config = {
  base: "http://127.0.0.1:1234/v1",
  name: "Studio",
  model: "models/chat",
  protocol: "chat",
};
test("model keys are hidden, origin-bound and never reused for a different protocol", (t) => {
  const { store: s, id } = setup(t);
  const key = "test-value-894658";
  const model = s.saveModel({ ...config, key });
  s.choose(null, model);
  assert.equal(s.connection(id).key, key);
  assert.ok(!JSON.stringify(s.models()).includes(key));
  const row = s.db.prepare("select * from models").get();
  assert.equal(Buffer.from(row.secret).toString(), [...key].reverse().join(""));
  assert.ok(!row.body.includes(key));
  assert.throws(
    () =>
      s.saveModel({ ...config, id: model, base: "https://remote.invalid/v1" }),
    /different endpoint/,
  );
  assert.throws(() =>
    s.saveModel({ ...config, id: model, protocol: "messages" }),
  );
  s.saveModel({ ...config, id: model, model: "new" });
  assert.equal(s.connection(id).key, key);
  s.saveModel({ ...config, id: model, clearKey: true });
  assert.equal(s.connection(id).key, "");
  s.vault = { isEncryptionAvailable: () => false };
  assert.throws(() => s.saveModel({ ...config, key }), /unavailable/);
});
test("the workspace default and bot override remain independent across restarts", (t) => {
  const { store: s, id, file } = setup(t);
  const second = s.create({ name: "Other" });
  const model = s.saveModel(config);
  s.choose(null, model);
  s.choose(id, "apple");
  s.ui("writeClientPersistence", {
    key: "sand.client.account.local.draft",
    value: "draft",
  });
  s.ui("writeClientPersistence", {
    key: "sand.client.account.other.draft",
    value: "ignore",
  });
  const other = new Store(file, vault);
  try {
    assert.equal(other.connection(id).id, "apple");
    assert.equal(other.connection(second.id).id, model);
    assert.deepEqual(
      other.ui("readManyClientPersistence", {
        include: ["sand.", "sand.client.account.local."],
        exclude: ["sand.client.account."],
      }),
      { "sand.client.account.local.draft": "draft" },
    );
    other.removeModel(model);
    assert.equal(s.modelId(second.id), "apple");
  } finally {
    other.close();
  }
});
test("replayed prompt acceptance is idempotent during streaming and on restart", async (t) => {
  let calls = 0;
  const { c, id, prompt, file } = setup(t, async (_, opts) => {
    calls++;
    opts.onText("partial");
    return "final";
  });
  c.send(prompt);
  c.send(prompt);
  assert.throws(() => c.send({ ...prompt, prompt: "altered" }));
  assert.throws(() => c.send({ ...prompt, clientNonce: "next" }), /Wait/);
  await c.active.get(id).done;
  assert.equal(calls, 1);
  const reopened = new Store(file, vault);
  const second = new Coordinator(reopened, {
    infer: () => {
      throw Error("Unexpected replay");
    },
  });
  try {
    assert.ok(second.send(prompt).accepted);
    assert.equal(second.active.size, 0);
    assert.equal(
      second.call("promptAcceptanceStatus", prompt).outcome,
      "accepted",
    );
    assert.deepEqual(
      second.call("openAgentTail", { id }).entries.map((m) => m.content),
      ["Hello", "final"],
    );
    assert.equal(
      second.call("searchMessages", { query: "FINAL" }).matches.length,
      1,
    );
    assert.deepEqual(second.rows()[0].lastEntry.text, "final");
  } finally {
    second.close();
    reopened.close();
  }
});
test("stopping quarantines late provider chunks and preserves a partial answer", async (t) => {
  const barrier = Promise.withResolvers(),
    running = Promise.withResolvers();
  const {
    c,
    id,
    prompt,
    store: s,
  } = setup(t, async (_, { onText, signal }) => {
    onText("first");
    running.resolve();
    await barrier.promise;
    assert.ok(signal.aborted);
    onText("late");
    return "late";
  });
  c.send(prompt);
  const done = c.active.get(id).done;
  await running.promise;
  assert.equal(c.call("interruptAgentRun", { id }).interrupted, true);
  barrier.resolve();
  await done;
  assert.match(s.page({ id }).entries.at(-1).content, /first.*Stopped/s);
  assert.equal(c.active.size, 0);
});
test("bot deletion cancels live work without recreating a transcript", async (t) => {
  const barrier = Promise.withResolvers(),
    running = Promise.withResolvers();
  const {
    c,
    id,
    prompt,
    store: s,
  } = setup(t, async () => {
    running.resolve();
    await barrier.promise;
    return "late";
  });
  const other = c.create({ name: "Spare" }).agentId;
  c.send(prompt);
  const done = c.active.get(id).done;
  await running.promise;
  c.call("deleteAgents", { ids: [id] });
  barrier.resolve();
  await done;
  assert.deepEqual(
    c.rows().map((b) => b.id),
    [other],
  );
  assert.equal(s.db.prepare("SELECT COUNT(*) AS n FROM entries").get().n, 0);
  assert.equal(s.get("main"), other);
});
test("group members receive the request and earlier replies in sequence", async (t) => {
  const seen = [];
  const {
    c,
    id,
    store: s,
  } = setup(t, async (_, args) => {
    seen.push(args);
    return "Reply " + seen.length;
  });
  const second = s.create({
    name: "Reviewer",
    description: "Review everything.",
  });
  const group = c.call("createGroup", {
    name: "Team",
    memberIds: [id, second.id],
  }).agentId;
  c.send({ agentId: group, clientNonce: "group", prompt: "Plan" });
  await c.active.get(group).done;
  assert.equal(seen.length, 2);
  assert.match(seen[1].instructions, /Review everything/);
  assert.match(seen[1].messages.at(-1).content, /Open Bot: Reply 1/);
  assert.equal(s.page({ id: group }).entries.length, 3);
  const entries = c.call("getAgentTranscriptTail", { id: group }).entries;
  assert.equal(entries[1].kind, "send-message");
  assert.equal(entries[1].author.id, id);
  assert.equal(entries[2].author.name, "Reviewer");
  assert.equal(entries[2].message.content, "Reply 2");
  assert.equal(s.page({ id }).entries.length, 0);
});
test("an accepted group turn keeps its original providers and instructions", async (t) => {
  const sent = [];
  const {
    c,
    id,
    store: s,
  } = setup(t, async (model, request) => {
    sent.push([model.model, request.instructions]);
    return "Acknowledged.";
  });
  const reviewer = s.create({ name: "Reviewer" });
  const group = c.create({ memberAgentIds: [id, reviewer.id] }, true).agentId;
  s.update(group, { instructions: "Collaborate." });
  s.update(reviewer.id, { instructions: "Check facts." });
  c.send({ agentId: group, clientNonce: "1", prompt: "Plan" });
  s.choose(null, s.saveModel(config));
  s.update(reviewer.id, { instructions: "Use the new server." });
  await c.active.get(group).done;
  assert.deepEqual(
    sent.map(([name]) => name),
    ["On-device", "On-device"],
  );
  assert.match(sent[1][1], /Collaborate\.\nCheck facts\./);
  assert.doesNotMatch(sent[0][1], /Check facts/);
});
test("only selected attachments reach model context and deleting a bot removes its files", async (t) => {
  let received;
  const {
    c,
    id,
    prompt,
    attachments: f,
  } = setup(t, async (_, { messages }) => {
    received = messages;
    return "ok";
  });
  assert.equal(f.stage("test", Buffer.from([0, 1, 2])).ok, false);
  assert.throws(() => f.read("../secret", true));
  const key = f.stage("../../memo.txt", Buffer.from("Cyan")).path;
  assert.ok(!key.includes("/"));
  c.send({ ...prompt, attachmentPaths: [key] });
  await c.active.get(id).done;
  assert.match(received[0].content, /memo.txt\nCyan/);
  const tail = c.call("getAgentTranscriptTail", { id });
  assert.equal(tail.entries[0].kind, "user-attachment");
  assert.equal(tail.entries[0].file_name, "memo.txt");
  assert.ok(!JSON.stringify(tail).includes("Cyan"));
  const exported = c.store.exportChat(id);
  assert.match(exported, /memo\.txt/);
  assert.match(exported, /Hello/);
  assert.doesNotMatch(exported, /Cyan|attachmentPaths|clientNonce/);
  c.discardAttachment(key);
  assert.equal(f.preview(key, "text").text, "Cyan");
  assert.equal(f.preview(key, "bytes").bytes.toString(), "Cyan");
  assert.equal(f.preview(key, "bytes", 3).kind, "too-large");
  assert.equal(f.preview(key, "media"), null);
  c.call("deleteAgents", { ids: [id] });
  assert.equal(fs.readdirSync(f.dir).length, 0);
});
test("an image is available to each member on its originating turn only", async (t) => {
  const seen = [];
  const {
    c,
    id,
    store: s,
    attachments: f,
  } = setup(t, async (_, opts) => {
    seen.push(opts.messages.filter((m) => m.images).length);
    return "Image test";
  });
  const other = s.create({ name: "Reviewer" });
  const group = c.create({ memberIds: [id, other.id] }, true).agentId;
  const image = f.stage(
    "photo.png",
    Buffer.from("89504e470d0a1a0a", "hex"),
  ).path;
  assert.equal(f.preview(image, "text").kind, "binary");
  assert.match(f.preview(image, "media").src, /^data:image\/png;base64,/);
  c.send({ agentId: group, clientNonce: "one", attachmentPaths: [image] });
  await c.active.get(group).done;
  c.send({ agentId: group, clientNonce: "two", prompt: "Continue" });
  await c.active.get(group).done;
  assert.deepEqual(seen, [1, 1, 0, 0]);
});
test("conversation pages do not skip or mix messages when sequences interleave", (t) => {
  const { store: s, id } = setup(t);
  const other = s.create({ name: "Other" });
  for (let i = 0; i < 6; i++)
    s.saveEntry(i % 2 ? other.id : id, { id: String(i), content: String(i) });
  const page = s.page({ id, limit: 2 });
  assert.deepEqual(
    page.entries.map((m) => m.id),
    ["2", "4"],
  );
  assert.deepEqual(
    s.page({ id, beforeSeq: page.nextBeforeSeq }).entries.map((m) => m.id),
    ["0"],
  );
});
test("a crashed stream is finalized once and never automatically billed again", (t) => {
  const { store: s, id, file } = setup(t);
  s.saveEntry(id, {
    id: "unfinished",
    content: "prefix",
    isStreaming: true,
    role: "assistant",
  });
  const recovered = new Store(file, vault);
  try {
    const msg = recovered.page({ id }).entries[0];
    assert.equal(msg.interrupted, true);
    assert.equal(msg.isStreaming, false);
    assert.match(msg.content, /prefix.*interrupted/s);
  } finally {
    recovered.close();
  }
});
test("removing a bot's model cannot expose it to a different remote workspace default", (t) => {
  const { store: s, id } = setup(t);
  const remote = s.saveModel({ ...config, base: "https://remote.example/v1" });
  const privateModel = s.saveModel(config);
  s.choose(null, remote);
  s.choose(id, privateModel);
  s.removeModel(privateModel);
  assert.equal(s.modelId(id), "apple");
  assert.equal(s.modelId(), remote);
  assert.equal(s.connection(id).protocol, "apple");
  s.choose(id, null);
  assert.equal(s.modelId(id), remote);
});

test("quoted replies use the selected text and cannot reach into a different conversation", async (t) => {
  const requests = [];
  const {
    store: s,
    c,
    id,
    prompt,
  } = setup(t, async (_, request) => {
    requests.push(request.messages);
    return "First line\nNext line";
  });
  c.send(prompt);
  await c.active.get(id).done;
  const answer = s.page({ id }).entries.at(-1);
  const other = s.create({ name: "Other" });
  const reply = {
    agentId: id,
    clientNonce: randomUUID(),
    replyToId: answer.id,
    prompt: "Which line?",
  };
  assert.throws(
    () => c.send({ ...reply, agentId: other.id }),
    /no longer available/,
  );
  assert.equal(s.page({ id: other.id }).entries.length, 0);
  c.send(reply);
  await c.active.get(id).done;
  assert.match(
    requests.at(-1).at(-1).content,
    /> First line\n> Next line\n\nWhich line\?/,
  );
  const user = c.call("getAgentTranscriptTail", { id }).entries.at(-2);
  assert.equal(user.content, "Which line?");
  assert.equal(user.replyTo, answer.id);
  assert.equal(user.context, undefined);
});

test("reactions toggle on individual messages and file cards without being sent to models", async (t) => {
  const {
    store: s,
    c,
    id,
    prompt,
    attachments,
  } = setup(t, async (_, request) => {
    assert.doesNotMatch(JSON.stringify(request.messages), /👍|😃|reactions/);
    return "Hello back";
  });
  const key = attachments.stage("test.txt", Buffer.from("memo")).path;
  c.send({ ...prompt, attachmentPaths: [key] });
  await c.active.get(id).done;
  const view = () => c.call("getAgentTranscriptTail", { id }).entries;
  const [file, user, answer] = view();
  function react(entryId, emoji, agentId = id) {
    c.call("reactToMessage", { agentId, entryId, emoji });
  }
  react(file.id, "👍");
  react(answer.id, "😃");
  assert.deepEqual(
    view().map((x) => x.reactions?.[0]?.emoji),
    ["👍", undefined, "😃"],
  );
  assert.throws(
    () => react(file.id, "👍", s.create({ name: "Other" }).id),
    /no longer available/,
  );
  assert.throws(() => react(user.id + "-7", "👍"), /no longer available/);
  react(answer.id, "😃");
  assert.deepEqual(view()[2].reactions, []);
  c.send({ ...prompt, clientNonce: randomUUID(), replyToId: file.id });
  await c.active.get(id).done;
  const quote = s.page({ id }).entries.at(-2).context;
  assert.match(quote, /\[File\] test.txt/);
  assert.doesNotMatch(quote, /memo/);
});

test("pin order survives other preference writes and bot removal without reviving old pins", (t) => {
  const { store: s, id } = setup(t);
  const b = s.create().id;
  const key = "sand.client.slice.account.local.ui-agent-refs";
  const read = () => JSON.parse(s.ui("readClientPersistence", { key })).value;
  s.pin([b, id, id, "unknown"]);
  assert.deepEqual(read().pinnedAgentIds, [b, id]);
  s.ui("writeClientPersistence", {
    key,
    value: JSON.stringify({
      schemaVersion: 1,
      value: { pinnedAgentIds: [id], otherOption: true },
    }),
  });
  assert.deepEqual(read().pinnedAgentIds, [b, id]);
  assert.equal(read().otherOption, true);
  s.deleteBots([id]);
  assert.deepEqual(read().pinnedAgentIds, [b]);
  assert.equal(read().otherOption, true);
  s.pin([]);
  assert.deepEqual(read().pinnedAgentIds, []);
});

test("removing a saved connection aborts a queued group speaker before it receives chat history", async (t) => {
  const first = Promise.withResolvers();
  const sent = [];
  const {
    c,
    id,
    store: s,
  } = setup(t, async (model, { signal }) => {
    sent.push(model.id);
    first.resolve();
    await new Promise((resolve) =>
      signal.addEventListener("abort", resolve, { once: true }),
    );
    throw signal.reason;
  });
  const other = s.create({ name: "Second" });
  const model = s.saveModel({ ...config, key: "test-value" });
  s.choose(other.id, model);
  const group = s.create({ memberIds: [id, other.id] }, true);
  c.send({ agentId: group.id, clientNonce: "review", prompt: "Plan" });
  const job = c.active.get(group.id);
  await first.promise;
  s.saveModel({ ...config, id: model, name: "Only the label changed" });
  c.reconcileConnection(model);
  assert.ok(c.active.has(group.id));
  s.removeModel(model);
  c.reconcileConnection(model);
  await job.done;
  assert.equal(job.abort.signal.aborted, true);
  assert.equal(job.connections.size, 0);
  assert.deepEqual(sent, ["apple"]);
  assert.match(s.page({ id: group.id }).entries.at(-1).content, /Stopped/);
});

test("changing image consent or credentials cancels accepted requests while unrelated connections continue", async (t) => {
  const { store: s, c, id, prompt } = setup(t);
  const model = s.saveModel({ ...config, images: true });
  s.choose(id, model);
  const other = s.create().id;
  c.send(prompt);
  c.send({ ...prompt, agentId: other });
  const jobs = [...c.active.values()];
  s.saveModel({ ...config, id: model, images: false });
  c.reconcileConnection(model);
  assert.equal(c.active.has(id), false);
  assert.equal(c.active.has(other), true);
  c.send({ ...prompt, clientNonce: "key change" });
  jobs.push(c.active.get(id));
  c.reconcileConnection(model, true);
  assert.equal(c.active.has(id), false);
  await Promise.all(jobs.map((j) => j.done));
  assert.equal(s.page({ id: other }).entries.at(-1).content, "Ready");
});

test("PDF input sends extracted text, previews locally and deletes both copies with the chat", async (t) => {
  let received;
  const {
    attachments: f,
    c,
    id,
    prompt,
    store: s,
  } = setup(t, async (_, request) => {
    received = request.messages.at(-1);
    return "Noted.";
  });
  const original = Buffer.from("%PDF-1.4\nraw metadata and binary content");
  f.extractPdf = async (b) => {
    assert.deepEqual(b, original);
    return { text: "Visible content" };
  };
  const { path: key } = await f.stage("report.pdf", original);
  assert.ok(key);
  c.send({ ...prompt, attachmentPaths: [key] });
  await c.active.get(id).done;
  assert.equal(received.images, undefined);
  assert.match(received.content, /report\.pdf\nVisible content/);
  assert.doesNotMatch(received.content, /raw metadata/);
  assert.equal(f.preview(key, "text").text, "Visible content");
  assert.deepEqual(f.preview(key, "bytes").bytes, original);
  assert.doesNotMatch(s.exportChat(id), /Visible content|raw metadata/);
  c.call("deleteAgents", { ids: [id] });
  assert.equal(fs.existsSync(path.join(f.dir, key)), false);
  assert.equal(fs.existsSync(path.join(f.documents, key)), false);
});
test("unreadable PDFs fail before staging and missing extracts never fall back to raw bytes", async (t) => {
  const { attachments: f } = setup(t);
  const pdf = Buffer.from("%PDF-1.5");
  for (const result of [
    { problem: "locked" },
    { text: "   " },
    { text: "漢".repeat(100001) },
  ]) {
    f.extractPdf = async () => result;
    const answer = await f.stage("invalid.pdf", pdf);
    assert.equal(answer.ok, false);
    assert.deepEqual(fs.readdirSync(f.dir), []);
  }
  assert.equal(
    (await f.stage("false.pdf", Buffer.from("not a PDF"))).ok,
    false,
  );
  f.extractPdf = async () => ({ text: "File text" });
  const result = await f.stage("missing.pdf", pdf);
  fs.unlinkSync(path.join(f.documents, result.path));
  assert.throws(
    () => f.prepare([result.path], "Hello"),
    /PDF text unavailable/,
  );
});

test("a validated follow-up redirects streaming work but a retry or broken attachment never interrupts it", async (t) => {
  const first = Promise.withResolvers(),
    trash = Promise.withResolvers(),
    requests = [];
  const {
    c,
    store: s,
    id,
    prompt,
  } = setup(t, async (_, args) => {
    requests.push(args.messages);
    if (requests.length > 1) return "Updated plan";
    args.onText("Earlier plan");
    first.resolve(args.signal);
    await trash.promise;
    args.onText("late");
    return "late";
  });
  c.call("sendPrompt", prompt);
  const job = c.active.get(id);
  const signal = await first.promise;
  c.call("sendPrompt", prompt);
  const follow = { ...prompt, prompt: "Switch plans", clientNonce: "second" };
  assert.throws(() =>
    c.call("sendPrompt", { ...follow, attachmentPaths: ["does-not-exist"] }),
  );
  assert.throws(() =>
    c.call("sendPrompt", { ...follow, replyToId: "missing" }),
  );
  assert.equal(signal.aborted, false);
  assert.equal(c.active.get(id), job);
  c.call("sendPrompt", follow);
  assert.equal(signal.aborted, true);
  trash.resolve();
  await Promise.all([c.active.get(id).done, job.done]);
  assert.deepEqual(
    requests[1].map((m) => m.content),
    ["Hello", "Switch plans"],
  );
  assert.deepEqual(
    s.page({ id }).entries.map((m) => m.content),
    ["Hello", "Earlier plan\n\n_Stopped._", "Switch plans", "Updated plan"],
  );
});
test("Stop now cancels immediately without a paid call or future command replay", async (t) => {
  const sent = [];
  const {
    c,
    id,
    store: s,
    prompt,
  } = setup(t, async (_, args) => {
    sent.push(args.messages);
    return "Here";
  });
  c.call("sendPrompt", prompt);
  const job = c.active.get(id);
  const stop = { ...prompt, prompt: "Please stop now!", clientNonce: "stop" };
  c.call("sendPrompt", stop);
  assert.ok(!c.active.has(id));
  assert.ok(c.call("sendPrompt", stop).accepted);
  await job.done;
  assert.equal(sent.length, 0);
  assert.equal(s.page({ id }).entries.length, 3);
  assert.equal(c.call("promptAcceptanceStatus", stop).outcome, "accepted");
  c.call("sendPrompt", {
    ...prompt,
    prompt: "Stop repeating that answer",
    clientNonce: "new",
  });
  await c.active.get(id).done;
  assert.deepEqual(
    sent[0].map((m) => m.content),
    ["Hello", "Stop repeating that answer"],
  );
});
test("group recipients follow stable mention IDs, replies, mention order and @everyone", async (t) => {
  const { c, store: s, id } = setup(t);
  const second = s.create({ name: "Nova" }).id;
  const third = s.create({ name: "Nova Prime" }).id;
  const room = c.create(
    { name: "Meeting", memberAgentIds: [id, second, third] },
    true,
  ).agentId;
  const chips = (ids) =>
    JSON.stringify({
      type: "doc",
      content: [
        {
          type: "paragraph",
          content: ids.map((id) => ({
            type: "mention",
            attrs: { id, label: "Nova", mentionSuggestionChar: "@" },
          })),
        },
      ],
    });
  const ask = async (prompt, extra = {}) => {
    const m = { agentId: room, prompt, clientNonce: randomUUID(), ...extra };
    c.call("sendPrompt", m);
    const job = c.active.get(room);
    await job.done;
    return job.agents.map((m) => m.id);
  };
  assert.deepEqual(await ask("@Nova review", { richText: chips([second]) }), [
    second,
  ]);
  const replyToId = s.page({ id: room }).entries.at(-1).id;
  assert.deepEqual(await ask("Explain", { replyToId }), [second]);
  assert.deepEqual(await ask("@Open Bot explain", { replyToId }), [id]);
  assert.deepEqual(await ask("@Nova Prime, @Open Bot and @Nova review"), [
    third,
    id,
    second,
  ]);
  assert.deepEqual(await ask("Please @nova then @Open Bot and @nova again"), [
    second,
    id,
  ]);
  assert.deepEqual(
    await ask("abc@nova.com \x60@Nova\x60\n  > @Open Bot\n@Nova Prime"),
    [third],
  );
  assert.deepEqual(
    await ask("Everyone, please respond", {
      richText: chips(["__everyone__"]),
    }),
    [id, second, third],
  );
  assert.deepEqual(await ask("@everyone", { replyToId }), [id, second, third]);
  assert.deepEqual(
    await ask("@Nova @Open Bot", { richText: chips([second, id, second]) }),
    [second, id],
  );
  await assert.rejects(ask("@Missing feedback"), /group member/);
  await assert.rejects(
    ask("@Nova feedback", { richText: chips([randomUUID()]) }),
    /no longer/,
  );
  s.update(third, { name: "Nova" });
  await assert.rejects(ask("@Nova"), /group member/);
  assert.deepEqual(await ask("@Nova feedback", { richText: chips([third]) }), [
    third,
  ]);
  c.call("setGroupMembers", { id: room, memberIds: [id, third] });
  await assert.rejects(ask("More", { replyToId }), /no longer/);
});
test("profile photos stay out of the roster payload and are cleared on reset and deletion", (t) => {
  const { id, store: s, c } = setup(t);
  const image =
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4//8/AwAI/AL+KDvzeAAAAABJRU5ErkJggg==";
  const update = (pngBase64) =>
    c.call("setAgentAvatarBytes", { id, pngBase64 });
  const get = () => c.call("getAgentAvatar", { id });
  assert.equal(get().dataUrl, null);
  update(image);
  assert.ok(get().version);
  assert.equal(get().dataUrl, "data:image/png;base64," + image);
  assert.ok(!JSON.stringify(c.rows()).includes(image));
  assert.throws(() => update(image.slice(0, 46)));
  assert.throws(() => update("not-a-picture"));
  assert.throws(() => update(Buffer.from("<svg></svg>").toString("base64")));
  assert.ok(get().version);
  update(null);
  assert.deepEqual(get(), { version: null, dataUrl: null });
  update(image);
  c.call("deleteAgents", { ids: [id] });
  assert.equal(s.db.prepare("SELECT COUNT(*) AS n FROM avatars").get().n, 0);
});
test("fresh offline Windows profiles select an immutable text model without a server", (t) => {
  const options = { onDevice: false, offline: true };
  const s = new Store(":memory:", vault, options);
  t.after(() => s.close());
  const id = s.get("main");
  const model = s.connection(id);
  assert.deepEqual(model, {
    id: "qwen",
    protocol: "qwen",
    name: "Qwen 2.5 0.5B",
    model: "Qwen2.5-0.5B-Instruct-Q4_K_M",
  });
  assert.ok(Object.isFrozen(model));
  assert.deepEqual(s.models(), [model]);
  assert.equal(s.get("default"), "qwen");
  assert.equal(s.destinations(id).onDevice, true);
  assert.throws(() => s.removeModel("qwen"), /built in/);
  assert.throws(() => s.saveModel({ ...config, id: "qwen" }));
  assert.throws(() => s.choose(null, "apple"));
  const before = s.destinations(id).route;
  const remote = s.saveModel(config);
  s.choose(id, remote);
  assert.notEqual(s.destinations(id).route, before);
  assert.equal(s.destinations(id).onDevice, false);
  s.removeModel(remote);
  assert.throws(() => s.connection(id), /Choose a model/);
  s.choose(id, null);
  assert.equal(s.connection(id).id, "qwen");
});
test("installing offline support preserves unconfigured chats, workspace selection and bot overrides", (t) => {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "openbot-upgrade-"));
  const file = path.join(tmp, "workspace.sqlite");
  let s = new Store(file, vault, { onDevice: false });
  t.after(() => {
    s.close();
    fs.rmSync(tmp, { recursive: true, force: true });
  });
  const id = s.get("main");
  const second = s.create().id;
  const override = s.saveModel(config);
  s.choose(second, override);
  s.close();
  const offline = { onDevice: false, offline: true };
  s = new Store(file, vault, offline);
  assert.throws(() => s.connection(id), /Choose a model/);
  assert.equal(s.connection(second).id, override);
  const remote = s.saveModel({ ...config, model: "remote" });
  s.choose(null, remote);
  s.close();
  s = new Store(file, vault, offline);
  assert.equal(s.connection(id).id, remote);
  assert.equal(s.connection(second).id, override);
  s.choose(second, "qwen");
  assert.equal(s.connection(second).id, "qwen");
  assert.equal(s.connection(id).id, remote);
  const group = s.create({ memberIds: [id, second] }, true);
  assert.equal(s.destinations(group.id).onDevice, true);
  s.close();
  s = new Store(file, vault, { onDevice: false });
  assert.throws(() => s.connection(second), /Choose a model/);
  assert.equal(s.connection(id).id, remote);
  s.close();
  s = new Store(file, vault, offline);
  assert.equal(s.connection(second).id, "qwen");
});
test("desktops without Apple Intelligence wait for an explicit provider, including after removal", (t) => {
  const s = new Store(":memory:", vault, { onDevice: false });
  t.after(() => s.close());
  const id = s.get("main");
  assert.deepEqual(s.models(), []);
  assert.equal(s.destinations(id).onDevice, false);
  assert.equal(s.destinations(id).model, "No model selected");
  assert.throws(() => s.connection(id), /Choose a model/);
  const proxy = s.saveModel({
    ...config,
    base: "http://127.0.0.1:8317/v1",
    model: "custom",
  });
  s.choose(null, proxy);
  assert.equal(s.connection(id).model, "custom");
  const other = s.saveModel({ ...config, base: "https://other.invalid/v1" });
  s.choose(id, other);
  s.removeModel(other);
  assert.throws(() => s.connection(id), /Choose a model/);
  s.choose(id, null);
  assert.equal(s.connection(id).id, proxy);
  s.removeModel(proxy);
  assert.throws(() => s.connection(id), /Choose a model/);
});
test("research approval is bound to the selected connection and canceled instructions stay local", async (t) => {
  const seen = [];
  const {
    c,
    store: s,
    id,
    prompt,
  } = setup(t, async (c, args) => {
    seen.push(args.messages);
    return "Ready";
  });
  const task = Promise.withResolvers(),
    ready = Promise.withResolvers();
  c.research = () => {
    ready.resolve();
    return task.promise;
  };
  const ask = {
    ...prompt,
    prompt: "Review https://example.org/private?test=abc",
  };
  c.call("sendPrompt", ask);
  const job = c.active.get(id);
  await ready.promise;
  assert.equal(seen.length, 0);
  s.choose(id, s.saveModel(config));
  task.resolve("Approved text");
  await job.done;
  assert.equal(seen.length, 0);
  assert.match(s.page({ id }).entries.at(-1).content, /model changed/);
  c.research = async () => null;
  c.call("sendPrompt", { ...ask, clientNonce: "canceled" });
  await c.active.get(id).done;
  c.research = async () =>
    "Review this\n\nSource: https://example.org\n\nExcerpts";
  c.call("sendPrompt", { ...ask, clientNonce: "approved" });
  await c.active.get(id).done;
  assert.equal(seen.length, 1);
  assert.match(JSON.stringify(seen), /Excerpts/);
  assert.doesNotMatch(
    JSON.stringify(seen),
    /private|Approved text|test=abc|canceled/,
  );
  assert.doesNotMatch(
    JSON.stringify(c.call("getAgentTranscriptTail", { id })),
    /Excerpts/,
  );
});
test("stop and stale research approvals cannot deliver data, and background prompts never launch browsing", async (t) => {
  const seen = [];
  const { c, id, prompt } = setup(t, async (c, args) => {
    seen.push(args.messages);
    return "Done";
  });
  const ready = Promise.withResolvers(),
    deferred = Promise.withResolvers();
  let opens = 0;
  c.research = ({ signal }) => {
    opens++;
    ready.resolve(signal);
    return deferred.promise;
  };
  const ask = { ...prompt, prompt: "Read https://example.org/secret" };
  c.call("sendPrompt", ask);
  const job = c.active.get(id),
    signal = await ready.promise;
  c.stop(id);
  assert.ok(signal.aborted);
  deferred.resolve("stale response");
  await job.done;
  c.send({
    ...ask,
    clientNonce: "routine",
    prompt: "Read https://example.org/normal",
  });
  await c.active.get(id).done;
  assert.equal(opens, 1);
  assert.equal(seen.length, 1);
  assert.doesNotMatch(JSON.stringify(seen), /secret|stale/);
});

test("handoff reviews exactly the selected quote and task without either personal history or memory", async (t) => {
  const calls = [];
  const {
    c,
    id,
    prompt,
    store: s,
  } = setup(t, async (m, args) => {
    calls.push({
      model: m.model,
      messages: args.messages,
      instructions: args.instructions,
    });
    return "Checked";
  });
  const other = s.create({ name: "Quality Lead" }).id;
  const model = s.saveModel(config);
  s.choose(other, model);
  c.library.saveNote(other, "private preference");
  s.update(other, { instructions: "Act as editor." });
  for (const agentId of [id, other])
    s.saveEntry(agentId, {
      id: randomUUID(),
      role: "user",
      content: "private history",
      timestampMs: 1,
    });
  const quoted = randomUUID();
  s.saveEntry(id, {
    id: quoted,
    role: "assistant",
    content: "Selected text",
    timestampMs: 2,
  });
  const reviewed = [];
  c.confirmHandoff = async (a) => {
    reviewed.push(a);
    return true;
  };
  const ask = {
    ...prompt,
    prompt: "Ask @Quality Lead to review",
    replyToId: quoted,
  };
  c.call("sendPrompt", ask);
  await c.active.get(id).done;
  assert.equal(reviewed.length, 1);
  assert.equal(reviewed[0].receiver, "Quality Lead");
  assert.match(reviewed[0].destination, /127.0.0.1/);
  assert.equal(calls[0].model, config.model);
  assert.match(calls[0].instructions, /Act as editor/);
  assert.equal(calls[0].messages.length, 1);
  assert.equal(calls[0].messages[0].content, reviewed[0].text);
  assert.match(reviewed[0].text, /Selected text[\s\S]*review/);
  assert.doesNotMatch(
    JSON.stringify(calls),
    /private history|private preference/,
  );
  for (const chat of [id, other]) {
    const last = s.page({ id: chat }).entries.at(-1);
    assert.equal(last.content, "Checked");
    assert.ok(last.localOnly);
  }
  assert.equal(s.page({ id }).entries.at(-1).senderAgentId, other);
  assert.equal(c.active.size, 0);
  assert.ok(c.call("sendPrompt", ask).accepted);
  assert.equal(reviewed.length, 1);
  c.call("sendPrompt", { ...prompt, clientNonce: "follow", prompt: "Thanks" });
  await c.active.get(id).done;
  assert.doesNotMatch(JSON.stringify(calls.at(-1)), /Checked|Ask @Quality/);
});
test("a pending handoff cannot reach a changed recipient or run after cancellation", async (t) => {
  let sends = 0;
  const {
    c,
    id,
    store: s,
    prompt,
  } = setup(t, async () => {
    sends++;
    return "No";
  });
  const other = s.create({ name: "Beta" }).id;
  c.confirmHandoff = async () => false;
  c.call("sendPrompt", { ...prompt, prompt: "Have Beta check" });
  await c.active.get(id).done;
  assert.equal(s.page({ id: other }).entries.length, 0);
  c.confirmHandoff = async () => {
    s.choose(other, s.saveModel(config));
    return true;
  };
  c.call("sendPrompt", {
    ...prompt,
    clientNonce: "two",
    prompt: "Have Beta check this",
  });
  await c.active.get(id).done;
  assert.match(s.page({ id }).entries.at(-1).content, /changed/);
  assert.equal(sends, 0);
  assert.throws(
    () =>
      c.call("sendPrompt", {
        ...prompt,
        clientNonce: "three",
        prompt: "Ask @Nobody to review",
      }),
    /Choose one/,
  );
  assert.equal(s.page({ id: other }).entries.length, 0);
});
test("either bot can stop a handoff and late tokens do not reach either transcript", async (t) => {
  const started = Promise.withResolvers(),
    wait = Promise.withResolvers();
  const {
    c,
    id,
    prompt,
    store: s,
  } = setup(t, async (_, { onText, signal }) => {
    onText("Started");
    started.resolve(signal);
    await wait.promise;
    onText("Stale");
    return "Stale";
  });
  const other = s.create({ name: "Beta" }).id;
  c.confirmHandoff = async () => true;
  c.call("sendPrompt", { ...prompt, prompt: "Ask Beta to do it" });
  const job = c.active.get(id);
  const signal = await started.promise;
  assert.equal(job, c.active.get(other));
  assert.ok(c.stop(other));
  assert.ok(signal.aborted);
  wait.resolve();
  await job.done;
  assert.equal(c.active.size, 0);
  for (const chat of [id, other])
    assert.equal(
      s.page({ id: chat }).entries.at(-1).content,
      "Started\n\n_Stopped._",
    );
});

test("a duplicate starts without private history, group permissions or scheduled work", async (t) => {
  const { duplicate } = require("../profiles.cjs");
  const { store: s, c, id, prompt } = setup(t);
  s.update(id, {
    instructions: "Edit carefully",
    speaker: "chosen",
    description: "Editor",
    notificationsEnabled: true,
    useMemoryInGroups: true,
  });
  const image =
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4//8/AwAI/AL+KDvzeAAAAABJRU5ErkJggg==";
  s.setAvatar(id, image);
  c.library.saveNote(id, "My private memory");
  c.library.saveSkill(id, "Edit", "Refine the draft");
  s.choose(id, s.saveModel({ ...config, key: "kept local" }));
  c.send(prompt);
  await c.active.get(id).done;
  c.routines.call("createAgentAutomation", {
    id,
    spec: {
      name: "Check",
      prompt: "Review",
      trigger: { type: "cron", schedule: "15 9 * * 1-5" },
    },
  });
  const copy = duplicate(c, id);
  assert.equal(copy.name, "Open Bot copy");
  assert.equal(copy.speaker, "chosen");
  assert.equal(copy.instructions, "Edit carefully");
  assert.equal(copy.notificationsEnabled, false);
  assert.equal(s.get("main"), id);
  assert.equal(s.get("selected"), copy.id);
  assert.equal(s.modelId(copy.id), s.modelId(id));
  assert.equal(s.models().length, 2);
  assert.equal(s.avatar(id).dataUrl, s.avatar(copy.id).dataUrl);
  assert.equal(s.page({ id: copy.id }).entries.length, 0);
  const data = c.library.snapshot(copy.id);
  assert.equal(data.useMemoryInGroups, false);
  assert.deepEqual(data.notes, []);
  assert.equal(data.skills[0].enabled, true);
  const [draft] = c.routines.all(copy.id);
  assert.notEqual(draft.id, c.routines.all(id)[0].id);
  assert.equal(draft.isEnabled, false);
  assert.equal(draft.nextRunAt, null);
  assert.equal(draft.prompt, "Review");
  assert.deepEqual(draft.runs, []);
  assert.equal(duplicate(c, id).name, "Open Bot copy 2");
  const team = s.create({ memberIds: [id, copy.id] }, true);
  assert.throws(() => duplicate(c, team.id), /individual/);
});
test("chat reset keeps only file cards, saved data and unrelated conversations", async (t) => {
  const { reset } = require("../profiles.cjs");
  const { store: s, c, id, prompt, attachments } = setup(t);
  const other = s.create({ name: "Other" });
  const file = attachments.stage("example.txt", Buffer.from("File excerpt"));
  s.pin([id, other.id]);
  c.library.saveNote(id, "My separate note");
  c.send({
    ...prompt,
    attachmentPaths: [file.path],
    prompt: "Discard this message",
  });
  await c.active.get(id).done;
  c.send({ ...prompt, agentId: other.id });
  await c.active.get(other.id).done;
  c.send({ ...prompt, clientNonce: "pending" });
  const job = c.active.get(id);
  reset(c, id);
  await job.done;
  const saved = s.page({ id }).entries;
  assert.equal(saved.length, 1);
  assert.doesNotMatch(
    JSON.stringify(saved),
    /File excerpt|Discard this message|Ready|Hello/,
  );
  assert.equal(saved[0].localOnly, true);
  const [card] = c.displayEntries(saved[0]);
  assert.equal(card.file_path, file.path);
  assert.deepEqual(s.pins(), [id, other.id]);
  assert.equal(s.page({ id: other.id }).entries.length, 2);
  assert.equal(c.library.notes(id).length, 1);
  assert.equal(
    fs.readFileSync(attachments.file(file.path), "utf8"),
    "File excerpt",
  );
  c.call("deleteAgents", { ids: [id] });
  assert.throws(() => attachments.file(file.path));
});
test("group creation and changes count distinct members and stop at six", (t) => {
  const { store: s, c } = setup(t);
  const ids = Array.from(
    { length: 7 },
    (_, n) => s.create({ name: "Bot " + n }).id,
  );
  const team = s.create({ memberIds: [...ids.slice(1), ids[1]] }, true);
  assert.equal(team.memberIds.length, 6);
  assert.throws(() => s.create({ memberIds: ids }, true), /six/);
  assert.throws(
    () => c.call("setGroupMembers", { id: team.id, memberIds: ids }),
    /six/,
  );
});

test("approved assignments wait for a busy bot and keep its current reply intact", async (t) => {
  const first = Promise.withResolvers();
  const calls = [];
  const {
    c,
    id,
    prompt,
    store: s,
  } = setup(t, async (_, { messages }) => {
    calls.push(messages.at(-1).content);
    return calls.length === 1 ? first.promise : "Reviewed";
  });
  const other = s.create({ name: "Beta" }).id;
  c.confirmHandoff = async () => true;
  c.call("sendPrompt", { ...prompt, agentId: other });
  const original = c.active.get(other);
  c.call("sendPrompt", {
    ...prompt,
    clientNonce: "review",
    prompt: "Ask Beta to review",
  });
  const queued = c.active.get(id);
  await new Promise(setImmediate);
  assert.equal(c.active.get(other), original);
  assert.deepEqual(calls, ["Hello"]);
  first.resolve("Original");
  await queued.done;
  assert.deepEqual(calls, ["Hello", "review"]);
  assert.deepEqual(
    s.page({ id: other }).entries.map((e) => e.content),
    ["Hello", "Original", "review", "Reviewed"],
  );
  assert.equal(c.active.size, 0);
});

for (const reason of ["stop", "change model", "stop recipient"]) {
  test("queued assignments handle " + reason, async (t) => {
    const first = Promise.withResolvers();
    let sends = 0;
    const {
      c,
      id,
      prompt,
      store: s,
    } = setup(t, async () => (++sends === 1 ? first.promise : "Sent"));
    const other = s.create({ name: "Beta" }).id;
    c.confirmHandoff = async () => true;
    c.call("sendPrompt", { ...prompt, agentId: other });
    const original = c.active.get(other);
    c.call("sendPrompt", {
      ...prompt,
      clientNonce: "next",
      prompt: "Ask Beta to review",
    });
    const queued = c.active.get(id);
    await new Promise(setImmediate);
    if (reason === "stop") {
      c.stop(id);
      await queued.done;
      assert.equal(c.active.get(other), original);
    } else if (reason === "change model") {
      s.choose(other, s.saveModel(config));
    } else {
      c.stop(other);
      await queued.done;
    }
    first.resolve("Original");
    await Promise.all([original.done, queued.done]);
    assert.equal(sends, reason === "stop recipient" ? 2 : 1);
    if (reason === "change model")
      assert.match(s.page({ id }).entries.at(-1).content, /changed/);
    assert.equal(c.active.size, 0);
  });
}

test(
  "mutual assignments break the wait cycle and complete the earlier request",
  { timeout: 3000 },
  async (t) => {
    const { c, id, prompt, store: s } = setup(t);
    s.update(id, { name: "Alpha" });
    const other = s.create({ name: "Beta" }).id;
    c.confirmHandoff = async () => true;
    c.call("sendPrompt", { ...prompt, prompt: "Ask Beta to review" });
    c.call("sendPrompt", {
      ...prompt,
      agentId: other,
      clientNonce: "back",
      prompt: "Ask Alpha to check",
    });
    await Promise.all([c.active.get(id).done, c.active.get(other).done]);
    assert.ok(
      s
        .page({ id: other })
        .entries.some((e) => e.content.includes("waiting on each other")),
    );
    assert.equal(s.page({ id }).entries.at(-1).content, "Ready");
    assert.equal(c.active.size, 0);
  },
);
