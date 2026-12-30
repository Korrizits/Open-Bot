"use strict";
const { randomUUID } = require("node:crypto");
const { taskFor } = require("./browser/tasks.cjs");
const { Library, command } = require("./library.cjs");
const { speakers, isStop, delegateTo } = require("./chat.cjs");
const { Routines, routineDraft } = require("./routines.cjs");
const { imagePrompt, createPicture } = require("./pictures.cjs");
const { saveRequest } = require("./results.cjs");
const { generate } = require("./models.cjs");
const { string } = require("./store.cjs");

const emptyLists = new Set([
  "getTrays",
  "getAsyncTasks",
  "getAgentWorkflows",
  "getSubagents",
  "takeTeachLearningPrompts",
  "skillsCatalog",
  "syncPluginSkills",
  "getConversationOutline",
]);
const noData = new Set([
  "getBotTemplateForSourceAgent",
  "getCloudAgentInfo",
  "getForeverBoxStatus",
  "noteMountedAgent",
  "noteTranscriptOpened",
  "restoreTemporalAgentRouting",
  "dismissAgentSuggestions",
]);
function entry(role, content, extra = {}) {
  return {
    kind: "message",
    id: randomUUID(),
    role,
    content,
    timestampMs: Date.now(),
    ...extra,
  };
}
function history(entries, agent) {
  const result = [];
  let left = 160000;
  let currentTurn = true;
  for (const m of entries.slice().reverse()) {
    if (
      m.localOnly ||
      m.interrupted ||
      m.isStreaming ||
      !["user", "assistant"].includes(m.role)
    )
      continue;
    const own = m.senderAgentId === undefined || m.senderAgentId === agent.id;
    const role = own ? m.role : "user";
    const content = (own ? "" : m.senderName + ": ") + (m.context || m.content);
    const images = currentTurn && m.images?.length ? m.images : undefined;
    if (m.role === "user") currentTurn = false;
    if (!content && !images) continue;
    if (left < content.length && result.length && !images) break;
    left -= content.length;
    // Images are sent only on their originating turn.
    result.unshift({
      role,
      content,
      ...(images ? { images } : {}),
    });
  }
  while (result[0]?.role === "assistant") result.shift();
  return result;
}
class Coordinator {
  constructor(
    store,
    {
      helper,
      notify = () => {},
      infer = generate,
      attachments,
      research,
      confirmHandoff,
      confirmImage,
    } = {},
  ) {
    this.store = store;
    this.helper = helper;
    this.notify = notify;
    this.infer = infer;
    this.attachments = attachments;
    this.research = research;
    this.confirmHandoff = confirmHandoff;
    this.confirmImage = confirmImage;
    this.active = new Map();
    this.ports = new Set();
    this.closed = false;
    this.library = new Library(store);
    this.routines = new Routines(store, this);
  }
  connect(port) {
    let ready = false;
    port.on("close", () => this.ports.delete(port));
    port.on("message", async ({ data: f }) => {
      if (!ready) {
        if (
          f?.phase !== "hello" ||
          f.kind !== "lifecycle" ||
          f.protocolVersion !== 3
        ) {
          port.close();
          return;
        }
        ready = true;
        this.ports.add(port);
        port.postMessage({
          kind: "lifecycle",
          phase: "ready",
          protocolVersion: 3,
        });
        return;
      }
      if (f?.kind !== "request" || typeof f.requestId !== "string") return;
      let outcome;
      try {
        const value = await this.call(f.method, f.args ?? {});
        outcome = { status: "ok", value: value ?? null };
      } catch (e) {
        this.notify("error", e.message);
        outcome = {
          status: "failed",
          failure: { code: "source/provider-unavailable", message: e.message },
        };
      }
      if (this.ports.has(port))
        port.postMessage({ kind: "reply", requestId: f.requestId, outcome });
    });
    port.start();
  }
  emit(family, payload) {
    if (this.closed) return;
    for (const port of this.ports)
      port.postMessage({ kind: "event", family, payload });
  }
  rows() {
    const s = this.store;
    const selected = s.get("selected");
    return s.bots().map((b) => {
      const last = s.page({ id: b.id, limit: 1 }).entries.at(-1);
      return {
        ...b,
        isActive: b.id === selected,
        isRunning: this.active.has(b.id),
        isRunningTurn: this.active.has(b.id),
        lastMessageId: last?.id ?? null,
        newestEntryId: last?.id ?? null,
        lastEntry: last
          ? {
              kind: "text",
              text: last.content.slice(0, 300),
              authorId: last.senderAgentId,
            }
          : null,
      };
    });
  }
  publish() {
    this.emit("agents", {
      agents: this.rows(),
      activeAgentId: this.store.get("selected"),
    });
    this.notify("bots");
  }
  publicEntry({
    context,
    images,
    interrupted,
    localOnly,
    attachmentSizes,
    fileReactions,
    ...rest
  }) {
    if (rest.senderAgentId)
      return {
        kind: "send-message",
        id: rest.id,
        author: {
          kind: "agent",
          id: rest.senderAgentId,
          name: rest.senderName,
        },
        message: { type: "text", content: rest.content },
        timestampMs: rest.timestampMs,
        streaming: !!rest.isStreaming,
        reactions: rest.reactions,
      };
    return rest;
  }
  displayEntries(message) {
    const item = this.publicEntry(message);
    if (!message.attachmentPaths?.length) return [item];
    const cards = message.attachmentPaths.map((file_path, i) => ({
      kind: "user-attachment",
      id: message.id + "-" + i,
      file_path,
      file_name: message.attachmentNames[i],
      reactions: message.fileReactions?.[i],
      byteSize: message.attachmentSizes?.[i],
      clientNonce: message.clientNonce,
      timestampMs: message.timestampMs,
      batchId: message.batchId,
      replyTo: message.replyTo,
    }));
    if (item.content) cards.push(item);
    return cards;
  }
  discardAttachment(key) {
    // The composer releases its temporary copy after acceptance. The transcript
    // still owns the file until its last reference is removed.
    const used = this.store.db
      .prepare(
        "SELECT 1 FROM entries AS e, json_each(e.body, '$.attachmentPaths') AS files WHERE files.value=? LIMIT 1",
      )
      .get(key);
    if (!used) this.attachments?.discard(key);
  }
  transcript(id, type, message) {
    this.emit("transcript", {
      type,
      agentId: id,
      entry: this.publicEntry(message),
    });
  }
  select(id) {
    if (!id) return;
    const s = this.store;
    const bot = s.bot(id);
    s.set("selected", id);
    if (bot.hasUnread) {
      s.update(id, {
        hasUnread: false,
        unreadCount: 0,
        lastViewedAt: Date.now(),
      });
      this.publish();
    }
    this.notify("selection", id);
  }
  create(args, group) {
    const s = this.store;
    const agent = s.create(args, group);
    if (!s.get("main")) s.set("main", agent.id);
    this.select(agent.id);
    this.publish();
    return {
      agent: { ...agent, isActive: true },
      transcript: [],
      agentId: agent.id,
    };
  }
  call(method, a = {}) {
    const s = this.store,
      id = a.id ?? a.agentId;
    if (
      /^(?:listAllAutomations|getAgentAutomations|createAgentAutomation|updateAgentAutomation|setAgentAutomationEnabled|deleteAgentAutomation|runAgentAutomationNow)$/.test(
        method,
      )
    )
      return this.routines.call(method, a);
    if (emptyLists.has(method)) return [];
    if (noData.has(method)) return null;
    switch (method) {
      case "getHostStatus":
        return {
          hostVersion: null,
          latestHostVersion: null,
          hostUpdateAvailable: null,
          isBusy: this.active.size > 0,
          capabilities: [],
        };
      case "getServerAgentRoster":
        return { agents: [], removedAgentIds: [] };
      case "listAgents":
        return this.rows();
      case "countAgents":
        return s.bots().length;
      case "getMainAgent":
        return { agentId: s.get("main"), teamId: null, ownerJobRole: null };
      case "setMainAgent":
        if (id) s.bot(id);
        s.set("main", id ?? null);
        return this.call("getMainAgent");
      case "ensureDefaultMainAgent":
        return s.get("main")
          ? { ...this.call("getMainAgent"), agent: s.bot(s.get("main")) }
          : this.create({ name: "Open Bot" });
      case "clearGeneratedRoomNameStamps":
        return { rooms: [] };
      case "getAgentAvatar":
        return s.avatar(id);
      case "setAgentAvatarBytes": {
        if (!Object.hasOwn(a, "pngBase64")) throw Error("Choose an avatar.");
        const updated = s.transaction(() => s.setAvatar(id, a.pngBase64));
        this.publish();
        return updated;
      }
      case "getBotTemplateExportPolicy":
        return { allowed: false };
      case "getTeachRecordingStatus":
        return {
          state: "idle",
          agentId: null,
          startedAtMs: null,
          maxDurationMs: 0,
          available: false,
        };
      case "getAgentChannels":
        return { manifests: [], connections: [] };
      case "getBoxSecretsStatus":
        return {
          keys: [],
          cardKeys: [],
          isApplied: false,
          lastAppliedAtMs: null,
        };
      case "isEgressTunnelAvailable":
      case "isAgentNetworkEnabled":
        return false;
      case "openAgentTail":
      case "getAgentTranscriptTail": {
        if (method === "openAgentTail") this.select(id);
        const page = s.page(a);
        return {
          ...page,
          entries: page.entries.flatMap((m) => this.displayEntries(m)),
        };
      }
      case "resolveAgentCreation":
        return { kind: "box" };
      case "createAgent":
      case "createGroup":
        return this.create(a, method === "createGroup");
      case "updateAgent": {
        const changes = {};
        for (const key of [
          "name",
          "description",
          "title",
          "avatarColor",
          "avatarShape",
        ])
          if (a.profile?.[key] != null)
            changes[key] = string(
              a.profile[key],
              key === "description" ? 10000 : 180,
              key !== "name",
            );
        const bot = s.update(id, changes);
        this.publish();
        return bot;
      }
      case "setGroupMembers": {
        const ids = [...new Set(a.memberIds ?? a.memberAgentIds ?? [])];
        if (ids.length > 6) throw Error("Groups support up to six bots.");
        if (!s.bot(id).isGroup || ids.some((x) => s.bot(x).isGroup))
          throw Error("Invalid group members.");
        const bot = s.update(id, { memberIds: ids });
        this.publish();
        return bot;
      }
      case "setAgentUnread":
        s.update(id, {
          hasUnread: !!a.isUnread,
          unreadCount: a.isUnread ? 1 : 0,
        });
        this.publish();
        return;
      case "setAgentHiddenFromSidebar":
        s.update(id, {
          isHiddenFromSidebar: !!(a.isHidden ?? a.isHiddenFromSidebar),
        });
        this.publish();
        return { stateUpdatedAt: Date.now() };
      case "setAgentNotifyOnUpdates": {
        const enabled = (a.enabled ?? a.isEnabled) === true;
        s.update(id, {
          notifyOnUpdatesEnabled: enabled,
          notificationsEnabled: enabled,
        });
        this.publish();
        return;
      }
      case "deleteAgents": {
        const ids = [...new Set(a.ids)];
        if (!ids.length) throw Error("Select a bot first.");
        for (const x of ids) s.bot(x);
        for (const [key, job] of this.active)
          if (ids.includes(key) || job.agents.some((x) => ids.includes(x.id)))
            this.stop(key, ids.includes(key));
        const keys = ids.flatMap((x) =>
          s.db
            .prepare(
              "SELECT json_extract(body,'$.attachmentPaths') AS paths FROM entries WHERE bot=? AND json_extract(body,'$.attachmentPaths') IS NOT NULL",
            )
            .all(x)
            .flatMap((r) => JSON.parse(r.paths)),
        );
        s.deleteBots(ids);
        for (const key of new Set(keys)) this.discardAttachment(key);
        this.publish();
        return { transcript: [] };
      }
      case "searchMessages":
      case "searchFiles":
        return this.search(a, method === "searchFiles");
      case "reactToMessage":
        return this.react(id, a);
      case "sendPrompt":
        return this.send(a, { direct: true });
      case "promptAcceptanceStatus": {
        const echo = s.echo(id, a.clientNonce);
        return echo
          ? {
              outcome: "accepted",
              acceptedAtMs: echo.timestampMs,
              echoEntryId: echo.id,
            }
          : { outcome: "unknown" };
      }
      case "kickstartAgent":
        return { isIntroductionInFlight: false };
      case "interruptAgentRun":
        return { interrupted: this.stop(id) };
      default:
        throw Error("This feature is unavailable in the local workspace.");
    }
  }
  target(id, key) {
    // Attachment cards use an entry ID followed by a file index. Resolve all
    // references within this conversation, even when a client supplies an ID.
    const match = /^([0-9a-f-]{36})-([0-9]|1[0-9])$/.exec(string(key, 256));
    const entry = this.store.entry(id, match?.[1] ?? key);
    const file = match ? Number(match[2]) : null;
    if (!entry || (file !== null && !entry.attachmentNames?.[file]))
      throw Error("This message is no longer available.");
    return { entry, file };
  }
  react(id, { entryId, emoji }) {
    string(emoji, 64);
    if (/[\x00-\x1f\x7f]/.test(emoji)) throw Error("Choose an emoji.");
    const { entry, file } = this.target(id, entryId);
    const current = this.active.get(id)?.current;
    const m = current?.id === entry.id ? current : entry;
    const reactions =
      file === null
        ? (m.reactions ??= [])
        : ((m.fileReactions ??= {})[file] ??= []);
    const index = reactions.findIndex(
      (r) => r.emoji === emoji && r.by === "me",
    );
    if (index >= 0) reactions.splice(index, 1);
    else {
      if (reactions.length >= 32)
        throw Error("Remove a reaction before adding another.");
      reactions.push({ emoji, by: "me" });
    }
    this.store.saveEntry(id, m);
    this.transcript(
      id,
      "updated",
      file === null ? m : this.displayEntries(m)[file],
    );
  }
  quote(id, entryId) {
    const { entry, file } = this.target(id, entryId);
    const text =
      file === null ? entry.content : "[File] " + entry.attachmentNames[file];
    const name =
      entry.role === "user" ? "the user" : entry.senderName || "the assistant";
    return (
      "Replying to " +
      name +
      ":\n> " +
      text.slice(0, 2000).replaceAll("\n", "\n> ") +
      (text.length > 2000 ? "…" : "") +
      "\n\n"
    );
  }
  search(a, files) {
    const q = string(a.query ?? "", 512, true)
      .trim()
      .toLowerCase();
    if (!q) return { matches: [], coverage: { kind: "complete" } };
    const matches = [];
    const rows = this.store.db.prepare(
      "SELECT bot,body FROM entries ORDER BY seq DESC",
    );
    for (const row of rows.iterate()) {
      if (a.agentId && a.agentId !== row.bot) continue;
      const m = JSON.parse(row.body);
      const text = files ? (m.attachmentNames || []).join(" ") : m.content;
      if (!text.toLowerCase().includes(q)) continue;
      matches.push({
        agentId: row.bot,
        entryId: m.id,
        messageId: m.id,
        timestampMs: m.timestampMs,
        role: m.role,
        content: text,
        text,
        snippet: text.slice(0, 400),
        entry: this.publicEntry(m),
      });
      if (matches.length === 100) break;
    }
    return {
      matches,
      coverage: { kind: matches.length === 100 ? "recent" : "complete" },
    };
  }
  send(a, { direct = false } = {}) {
    const s = this.store,
      id = a.agentId,
      bot = s.bot(id);
    const nonce = string(a.clientNonce, 256);
    const prompt = string(a.prompt ?? "", 100000, true);
    const existing = s.echo(id, nonce);
    if (existing) {
      if (existing.content !== prompt)
        throw Error("This message ID has already been used.");
      return { accepted: true };
    }
    if (!direct && this.active.has(id))
      throw Error("Wait for the current reply or stop it first.");
    const files = a.attachmentPaths?.length
      ? this.attachments?.prepare(a.attachmentPaths, prompt)
      : null;
    if (!files && !prompt.trim()) throw Error("Type a message first.");
    const user = entry("user", prompt, {
      clientNonce: nonce,
      ...files,
      ...(files ? { batchId: randomUUID() } : {}),
      ...(a.replyToId
        ? {
            replyTo: a.replyToId,
            context: this.quote(id, a.replyToId) + (files?.context || prompt),
          }
        : {}),
      ...(typeof a.richText === "string" && a.richText.length < 250000
        ? { richText: a.richText }
        : {}),
    });
    if (direct && isStop(user)) {
      const stopped = this.stop(id);
      return this.localReply(id, user, () =>
        stopped ? "Stopped." : "No work is running in this chat.",
      );
    }
    if (direct && !files && !user.replyTo) {
      if (/^\/help[.!?]*$/i.test(prompt.trim())) {
        return this.localReply(id, user, () =>
          [
            "**Quick guide**",
            "• Try “Remember that I prefer short replies” or “What do you remember?” in a bot’s own chat.",
            "• Save a skill called Brief: List the decision and the next steps. Then say “Use Brief”.",
            "• Try “Ask Nova to review this outline” if you have a bot named Nova. You’ll see the task before you send it.",
            "• In a group, mention @names or @everyone. Send “Stop now” to interrupt a reply.",
            "• Try “Read https://example.com/” or “Search the web for trail maps”. Choose what to share.",
            "• Type “Every weekday at 9 AM, plan my day” to review a routine. Use /routines to see your list.",
            "• Use /image followed by a description to review an image generation request. This needs an image model.",
            "• Type /save report.pdf or /save to choose a completed reply and file format. You can also open Files & replies in the File menu.",
          ].join("\n\n"),
        );
      }
      const output = saveRequest(prompt);
      if (output || /^\/save(?:\s|$)/i.test(prompt.trim())) {
        const receipt = this.localReply(id, user, () =>
          output
            ? "Choose the reply and where to save it in Files & replies."
            : "Choose Markdown, text, Word, PDF or an Excel table in Files & replies.",
        );
        this.notify("showResults", { id, ...output });
        return receipt;
      }
      const draft = routineDraft(prompt);
      if (draft) {
        this.stop(id);
        const result = this.localReply(
          id,
          user,
          () =>
            "I prepared a routine. Review the time and prompt, then choose Save routine to schedule it.",
        );
        this.notify("draftRoutine", { id, ...draft });
        return result;
      }
      if (
        /^(?:(?:list|show)(?: me)? (?:my |your )?routines|\/routines)[.!?]*$/i.test(
          prompt.trim(),
        )
      ) {
        this.stop(id);
        const list = this.routines.all(id);
        return this.localReply(
          id,
          user,
          () =>
            list
              .map(
                (a) =>
                  a.name +
                  " · " +
                  a.triggerDescription +
                  (a.isEnabled ? "" : " · paused"),
              )
              .join("\n\n") ||
            "No routines yet. Try “Every weekday at 9 AM, plan today’s priorities.”",
        );
      }
    }
    if (direct && !bot.isGroup && !files && !user.replyTo) {
      const operation = command(prompt);
      if (operation) {
        const receipt = this.localReply(id, user, () =>
          this.library.answer(id, operation),
        );
        this.stop(id);
        return receipt;
      }
    }
    const picture =
      direct && !bot.isGroup && !files && !user.replyTo
        ? imagePrompt(prompt)
        : null;
    if (picture) {
      user.localOnly = true;
      if (!s.models().find((m) => m.id === s.modelId(id))?.imageModel) {
        this.stop(id);
        return this.localReply(
          id,
          user,
          () =>
            "Add an image model in Models on a Chat Completions or Responses connection. No description was sent.",
        );
      }
    }
    const handoff =
      direct && this.confirmHandoff && !bot.isGroup && !files
        ? delegateTo(user, bot, s.bots())
        : null;
    if (handoff) {
      if (user.replyTo)
        handoff.text = this.quote(id, user.replyTo) + handoff.text;
      handoff.origin = id;
      handoff.route = s.destinations(handoff.agent.id).route;
      user.localOnly = true;
    }
    const plan =
      direct &&
      !picture &&
      this.research &&
      !bot.isGroup &&
      !files &&
      !user.replyTo
        ? taskFor(prompt)
        : null;
    if (plan) user.localOnly = true;
    const agents = bot.isGroup
      ? speakers(
          bot.memberIds.map((member) => s.bot(member)),
          user,
          user.replyTo && this.target(id, user.replyTo).entry.senderAgentId,
        )
      : [handoff?.agent || bot];
    if (!agents.length) throw Error("Add a bot to this group first.");
    // Snapshot every destination before accepting the prompt. A model change
    // midway through a multi-bot turn must not route history to a new endpoint.
    const connections = new Map(agents.map((a) => [a.id, s.connection(a.id)]));
    const job = {
      agents,
      handoff,
      picture,
      review: plan ? { plan, user, route: s.destinations(id).route } : null,
      guidance: new Map(
        agents.map((agent) => [
          agent.id,
          this.library.guidance(
            agent,
            bot.isGroup,
            handoff?.text || prompt,
            !!handoff,
          ),
        ]),
      ),
      connections,
      group: bot.isGroup ? bot : null,
      abort: new AbortController(),
      released: new AbortController(),
      current: null,
    };
    // Only a fresh, valid user turn may preempt a running reply. Before
    // acceptance, validate files, reply targets and every queued connection.
    if (direct) this.stop(id);
    s.transaction(() => {
      s.saveEntry(id, user);
      s.update(id, {
        lastActivityAt: user.timestampMs,
        hasUnread: false,
        unreadCount: 0,
      });
    });
    this.active.set(id, job);
    for (const card of this.displayEntries(user))
      this.transcript(id, "appended", card);
    this.publish();
    // Resolve the acceptance separately. The model never owns the renderer RPC lifetime.
    job.done = new Promise((resolve) => setImmediate(resolve))
      .then(() => this.run(id, job))
      .catch(() => {
        if (this.active.get(id) === job) {
          this.active.delete(id);
          this.releasePeer(job);
          this.publish();
          this.notify(
            "error",
            "Could not save this reply. Check available storage.",
          );
        }
      })
      .finally(() => job.released.abort());
    return { accepted: true };
  }
  localReply(id, user, respond) {
    const s = this.store;
    const reply = s.transaction(() => {
      const answer = entry("assistant", respond(), { localOnly: true });
      user.localOnly = true;
      s.saveEntry(id, user);
      s.saveEntry(id, answer);
      s.update(id, {
        lastActivityAt: answer.timestampMs,
        hasUnread: false,
        unreadCount: 0,
      });
      return answer;
    });
    this.transcript(id, "appended", user);
    this.transcript(id, "appended", reply);
    this.publish();
    return { accepted: true };
  }
  releasePeer(job, reply) {
    const peer = job.handoff?.agent.id;
    if (!peer || this.active.get(peer) !== job) return;
    this.active.delete(peer);
    this.finishMessage(
      peer,
      entry("assistant", reply?.content || "Handoff stopped.", {
        localOnly: true,
        interrupted: !reply || !!reply.interrupted,
      }),
    );
  }
  async startHandoff(id, job) {
    const s = this.store;
    const { agent, text, route } = job.handoff;
    const recipient = agent.id;
    const destination = s.destinations(recipient);
    const sender = s.bot(id).name;
    let problem;
    try {
      if (destination.route !== route)
        throw Error("The receiving model changed. Ask again.");
      const approved = await this.confirmHandoff({
        sender,
        receiver: agent.name,
        destination: destination.model,
        text,
        signal: job.abort.signal,
      });
      if (this.active.get(id) !== job) return false;
      if (!approved) throw Error("Handoff canceled. Nothing was sent.");
      // Only the sender is reserved while waiting. A stopped provider can
      // ignore cancellation, so wake on release rather than its final token.
      while (this.active.has(recipient)) {
        const busy = this.active.get(recipient);
        for (let cursor = busy; cursor; cursor = cursor.waitingFor) {
          if (cursor === job)
            throw Error(
              "These bots are waiting on each other. Try again later.",
            );
        }
        if (!job.waitingFor)
          this.notify(
            "queued",
            agent.name +
              " will start after the current task. Stop here to cancel.",
          );
        job.waitingFor = busy;
        const wake = AbortSignal.any([busy.released.signal, job.abort.signal]);
        await new Promise((resolve) =>
          wake.addEventListener("abort", resolve, { once: true }),
        );
        if (this.active.get(id) !== job) return false;
      }
      job.waitingFor = null;
      if (
        s.destinations(recipient).route !== route ||
        s.bot(recipient).name !== agent.name
      )
        throw Error("The receiving bot or model changed. Ask again.");
    } catch (e) {
      problem = e.message || "Couldn’t approve this handoff.";
    }
    if (this.active.get(id) !== job) return false;
    if (problem) {
      job.failed = true;
      job.connections.clear();
      this.active.delete(id);
      this.finishMessage(id, entry("assistant", problem, { localOnly: true }));
      this.publish();
      return false;
    }
    this.active.set(recipient, job);
    this.finishMessage(
      recipient,
      entry("user", text, {
        localOnly: true,
        senderAgentId: id,
        senderName: sender,
      }),
    );
    this.publish();
    return true;
  }
  async run(id, job) {
    const s = this.store;
    if (this.active.get(id) !== job) return;
    if (job.handoff && !(await this.startHandoff(id, job))) return;
    if (job.review) {
      const { plan, user, route } = job.review;
      let approved, problem;
      try {
        if (s.destinations(id).route !== route)
          throw Error(
            "The model changed. Ask again to review the new destination.",
          );
        approved = await this.research({
          id,
          plan,
          route,
          signal: job.abort.signal,
        });
        if (this.active.get(id) !== job) return;
        if (s.destinations(id).route !== route)
          throw Error("The model changed. The page was not sent.");
      } catch (e) {
        problem = e.message;
      }
      if (this.active.get(id) !== job) return;
      if (problem || !approved) {
        job.failed = true;
        this.active.delete(id);
        job.connections.clear();
        this.finishMessage(
          id,
          entry(
            "assistant",
            problem || "Browser request canceled. No page text was sent.",
            { localOnly: true },
          ),
        );
        this.publish();
        this.notify("busy", id);
        return;
      }
      // Never forward the original URL, search string or unedited page. Only
      // the reviewed question and excerpt become part of model history.
      const original = s.entry(id, user.id);
      s.saveEntry(id, { ...original, localOnly: false, context: approved });
      job.review = null;
    }
    for (const agent of job.agents) {
      if (this.active.get(id) !== job) return;
      const messages = job.handoff
        ? [{ role: "user", content: job.handoff.text }]
        : history(s.page({ id, limit: 120 }).entries, agent);
      const grouped = !!job.group;
      const msg = entry("assistant", "", {
        isStreaming: true,
        ...(job.handoff || job.picture ? { localOnly: true } : {}),
        ...(grouped || job.handoff
          ? {
              senderAgentId: agent.id,
              senderName: agent.name,
            }
          : {}),
      });
      job.current = msg;
      // The native working indicator is visible until the first token.
      this.notify("busy", id);
      let lastWrite = 0;
      const signal = AbortSignal.any([
        job.abort.signal,
        AbortSignal.timeout(300000),
      ]);
      try {
        const connection = job.connections.get(agent.id);
        if (job.picture) {
          const files = await createPicture({
            store: s,
            files: this.attachments,
            id,
            connection,
            prompt: job.picture,
            confirm: this.confirmImage,
            signal,
          });
          if (this.active.get(id) !== job) {
            this.discardAttachment(files.attachmentPaths[0]);
            return;
          }
          Object.assign(msg, files, {
            content:
              "Image created. Select the image to preview or save a copy.",
          });
        } else {
          const instructions = [
            "You are " + agent.name + ", a helpful assistant in Open Bot.",
            agent.title,
            agent.description,
            job.group?.instructions,
            agent.instructions,
            job.guidance.get(agent.id),
            job.handoff
              ? "Another bot has asked you to complete one task for the user. Reply directly as yourself. You have only the approved task and any quotation included with it."
              : "",
            grouped
              ? "This is a group conversation. Answer as yourself. Consider earlier replies from the other bots."
              : "",
            "You have no direct access to the user's computer or connected accounts. Do not claim actions you have not performed.",
          ]
            .filter(Boolean)
            .join("\n");
          msg.content = await this.infer(connection, {
            helper: this.helper,
            messages,
            instructions,
            signal,
            onText: (text) => {
              if (this.active.get(id) !== job || signal.aborted) return;
              msg.content = text;
              if (Date.now() - lastWrite >= 65) {
                s.saveEntry(id, msg);
                this.transcript(id, lastWrite ? "updated" : "appended", msg);
                lastWrite = Date.now();
              }
            },
          });
        }
      } catch (e) {
        if (this.active.get(id) !== job) return;
        job.failed = true;
        msg.interrupted = true;
        msg.content =
          (msg.content ? msg.content + "\n\n" : "") +
          (signal.aborted
            ? "The provider timed out. Try again."
            : e.message || "Model request failed.");
      }
      if (this.active.get(id) !== job) return;
      this.finishMessage(id, msg);
      this.releasePeer(job, msg);
      job.connections.delete(agent.id);
      job.current = null;
    }
    if (this.active.get(id) === job) {
      this.active.delete(id);
      this.publish();
      this.notify("busy", id);
      if (s.bot(id).notifyOnUpdatesEnabled)
        this.notify("finished", { id, failed: !!job.failed });
    }
  }
  reconcileConnection(modelId, keyChanged = false) {
    // A workspace selection change applies to the next turn. Removing the
    // actual connection or revoking its key also invalidates queued speakers.
    const next = this.store.models().find((model) => model.id === modelId);
    for (const [id, job] of this.active) {
      for (const previous of job.connections.values()) {
        if (previous.id !== modelId) continue;
        if (
          !next ||
          keyChanged ||
          previous.protocol !== next.protocol ||
          previous.base !== next.base ||
          previous.model !== next.model ||
          (job.picture && previous.imageModel !== next.imageModel) ||
          (previous.images && !next.images)
        ) {
          this.stop(id);
          break;
        }
      }
    }
  }
  finishMessage(id, msg) {
    const s = this.store;
    msg.isStreaming = false;
    const unseen = id !== s.get("selected");
    const exists = !!s.db
      .prepare("SELECT 1 FROM entries WHERE id=?")
      .get(msg.id);
    s.transaction(() => {
      s.saveEntry(id, msg);
      s.update(id, {
        lastActivityAt: Date.now(),
        ...(!unseen ? { lastViewedAt: Date.now() } : {}),
        hasUnread: unseen,
        unreadCount: unseen ? s.bot(id).unreadCount + 1 : 0,
      });
    });
    if (!exists && msg.attachmentPaths?.length) {
      for (const card of this.displayEntries(msg))
        this.transcript(id, "appended", card);
    } else this.transcript(id, exists ? "updated" : "appended", msg);
  }
  stop(id, deleting = false) {
    const job = this.active.get(id);
    if (!job) return false;
    if (job.handoff && job.handoff.origin !== id)
      return this.stop(job.handoff.origin, deleting);
    this.active.delete(id);
    job.abort.abort();
    job.released.abort();
    job.connections.clear();
    if (!deleting && job.handoff && !job.current)
      this.finishMessage(
        id,
        entry("assistant", "Handoff stopped.", { localOnly: true }),
      );
    if (!deleting && job.review && !job.current) {
      job.failed = true;
      this.finishMessage(
        id,
        entry("assistant", "Browser request stopped.", { localOnly: true }),
      );
    }
    if (!deleting && job.current) {
      const msg = job.current;
      job.failed = true;
      msg.interrupted = true;
      msg.content = (msg.content ? msg.content + "\n\n" : "") + "_Stopped._";
      this.finishMessage(id, msg);
    }
    this.releasePeer(job, deleting ? null : job.current);
    if (!deleting && !this.closed) this.publish();
    this.notify("busy", id);
    return true;
  }
  close() {
    this.closed = true;
    for (const id of this.active.keys()) this.stop(id);
    for (const port of this.ports) port.close();
    this.ports.clear();
  }
}
module.exports = { Coordinator, history };
