"use strict";

// Keep bot names, provider names and message contents off the lock screen.
// One notice per conversation, even when a group produces several replies.
function replyAlerts({ Notification, viewing, open, unavailable }) {
  const active = new Map();
  function remove(id) {
    const item = active.get(id);
    if (!item) return;
    active.delete(id);
    item.close();
  }
  function show(id, failed) {
    if (viewing(id)) return;
    try {
      if (!Notification.isSupported()) return unavailable();
      remove(id);
      const item = new Notification({
        title: "Open Bot",
        body: failed ? "A reply needs your attention." : "A reply is ready.",
        silent: true,
      });
      active.set(id, item);
      const current = () => active.get(id) === item;
      item.once("click", () => {
        if (!current()) return;
        remove(id);
        open(id);
      });
      item.once("close", () => {
        if (current()) active.delete(id);
      });
      item.once("failed", () => {
        if (!current()) return;
        active.delete(id);
        unavailable();
      });
      item.show();
    } catch {
      active.delete(id);
      unavailable();
    }
  }
  return {
    show,
    prune(bots) {
      if (!active.size) return;
      const enabled = new Set(
        bots()
          .filter((b) => b.notifyOnUpdatesEnabled)
          .map((b) => b.id),
      );
      for (const id of active.keys())
        if (!enabled.has(id) || viewing(id)) remove(id);
    },
    close() {
      for (const id of active.keys()) remove(id);
    },
  };
}
module.exports = { replyAlerts };
