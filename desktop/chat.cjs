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
module.exports = { speakers, isStop };
