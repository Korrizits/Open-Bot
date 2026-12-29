"use strict";
// Composer chips carry stable IDs. A mention of a removed member must never
// silently turn into a request to the whole room.
function chips(richText) {
  if (!richText) return [];
  let doc;
  try {
    doc = JSON.parse(richText);
  } catch {
    throw Error("Check the mentions in this message and try again.");
  }
  const stack = [doc],
    result = [];
  while (stack.length) {
    const node = stack.pop();
    if (node?.type === "mention" && node.attrs?.mentionSuggestionChar !== "/") {
      if (typeof node.attrs?.id !== "string" || !node.attrs.id)
        throw Error("Select a bot from the mention menu.");
      result.push(node.attrs.id);
    }
    if (Array.isArray(node?.content))
      for (let i = node.content.length - 1; i >= 0; --i)
        stack.push(node.content[i]);
  }
  return result;
}
function typedMentions(prompt, members) {
  // Pasted plain text and clients without mention chips. Ignore mail addresses,
  // quoted material, code blocks and URLs. Prefer the longest matching name.
  const text = prompt
    .normalize("NFC")
    .replace(/^[ \t]*>.*$/gm, "")
    .replace(
      /\x60{3}[\s\S]*?(?:\x60{3}|$)|\x60[^\x60\n]*\x60|https?:\/\/\S+/gi,
      " ",
    )
    .toLowerCase();
  const names = members
    .map((m) => [m.name.normalize("NFC").toLowerCase(), m.id])
    .sort((a, b) => b[0].length - a[0].length);
  const ids = [];
  for (const match of text.matchAll(/(?:^|[\s,(])@(?=[\p{L}\p{N}_])/gu)) {
    const start = match.index + match[0].length;
    const matches = (name) =>
      text.startsWith(name, start) &&
      !/^[\p{L}\p{M}\p{N}_-]/u.test(
        text.slice(start + name.length, start + name.length + 2),
      );
    if (matches("everyone")) {
      ids.push("__everyone__");
      continue;
    }
    const found = names.find(([name]) => matches(name));
    if (!found || names.filter(([name]) => name === found[0]).length !== 1)
      throw Error("Select a current group member from the @ menu.");
    ids.push(found[1]);
  }
  return ids;
}
function speakers(members, user, replyAuthor) {
  const mentions = chips(user.richText);
  const ids = new Set(
    mentions.length ? mentions : typedMentions(user.content, members),
  );
  if (!ids.size && replyAuthor) ids.add(replyAuthor);
  const all = ids.delete("__everyone__");
  const selected = [...ids].map((id) => {
    const member = members.find((m) => m.id === id);
    if (!member)
      throw Error(
        "That bot is no longer in this chat. Select a current group member.",
      );
    return member;
  });
  return all || !selected.length ? members : selected;
}
function isStop(user) {
  return (
    !user.replyTo &&
    !user.attachmentPaths &&
    /^(?:please\s+)?stop(?:\s+now)?[.!]*$/i.test(user.content.trim())
  );
}

// Ask @Reviewer to check a proposal. Explicitly quoted text can be added by
// the caller; no history, links or private notes are looked up here.
function delegateTo(user, source, bots) {
  const match = user.content
    .trim()
    .match(
      /^(?:please\s+)?(ask|have|hand\s*off\s+to|delegate\s+to|\/ask|\/handoff)\s+(@?)([\s\S]+)$/i,
    );
  if (!match) return null;
  const [, verb, at, request] = match;
  const current = bots.filter((b) => !b.isGroup && b.id !== source.id);
  const tokens = new Set(chips(user.richText));
  const named = current
    .filter((b) => {
      if (tokens.size && !tokens.has(b.id)) return false;
      const name = b.name;
      return (
        request.slice(0, name.length).toLowerCase() === name.toLowerCase() &&
        /^[\s,:]/.test(request.slice(name.length))
      );
    })
    .sort((a, b) => b.name.length - a.name.length);
  if (!named.length && !tokens.size && !at && /^(ask|have)$/i.test(verb))
    return null;
  const agent = named[0];
  if (!agent || tokens.size > 1 || named[1]?.name.length === agent.name.length)
    throw Error("Choose one other bot by name for this handoff.");
  const text = request
    .slice(agent.name.length)
    .replace(/^[,:\s]+(?:to\s+)?/i, "")
    .trim();
  if (!text || text.length > 2400)
    throw Error("Include a task of up to 2,400 characters for this bot.");
  return { agent, text };
}
module.exports = { speakers, isStop, delegateTo };
