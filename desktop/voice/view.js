"use strict";
const $ = (id) => document.getElementById(id);
const field = document.querySelector("textarea");
const status = $("status"),
  listen = $("listen"),
  submit = $("submit");
let mode,
  phase = "idle",
  prefix = "",
  round = 0;
function change(next, message) {
  phase = next;
  document.body.dataset.phase = next;
  field.readOnly = ["listening", "waiting", "starting"].includes(next);
  listen.textContent =
    next === "idle"
      ? "Start listening"
      : next === "speaking"
        ? "Stop reading"
        : next === "waiting"
          ? "Stop reply"
          : "Stop listening";
  submit.disabled = !field.value.trim() || field.readOnly;
  status.textContent = message;
}
function failure(text) {
  change("idle", text);
}
window.voice.events((event) => {
  if (event.state === "error") return failure(event.text);
  if (event.state === "listening")
    change("listening", "Listening on this device…");
  if (event.state === "partial" || event.state === "result") {
    field.value = (prefix + event.text).slice(0, 12000);
    if (event.state === "result")
      change(
        "idle",
        field.value
          ? "Review the transcript before continuing."
          : "No speech detected. Try again.",
      );
  }
  if (event.state === "speaking")
    change("speaking", "Reading the reply aloud…");
  if (event.state === "finished")
    change("idle", "Ready for your next message.");
});
field.oninput = () => {
  submit.disabled = !field.value.trim() || field.readOnly;
};
listen.onclick = async () => {
  if (phase !== "idle") {
    round++;
    await window.voice.request("stop");
    change("idle", "Stopped.");
    return;
  }
  prefix = field.value.trimEnd();
  if (prefix) prefix += " ";
  change("starting", "Starting on-device recognition…");
  const result = await window.voice.request("listen");
  if (result.error) failure(result.error);
};
submit.onclick = async () => {
  if (!field.value.trim() || field.readOnly) return;
  if (mode === "input") {
    const reply = await window.voice.request("draft", { text: field.value });
    if (reply.error) failure(reply.error);
    return;
  }
  const token = ++round;
  change("waiting", "Waiting for a reply…");
  const res = await window.voice.request("send", {
    text: field.value,
    speak: $("read").querySelector("input").checked,
  });
  if (round !== token) return;
  if (res.error) return failure(res.error);
  if (res.stopped) return change("idle", "Stopped.");
  field.value = "";
  $("answer").textContent = res.answer;
  $("answer").hidden = false;
  if (phase === "waiting") change("idle", "Ready for your next message.");
  field.focus();
};
document.onkeydown = (e) => {
  if (e.key === "Escape") window.close();
  if ((e.metaKey || e.ctrlKey) && e.key === "Enter") submit.click();
};
window.voice.request("load").then((info) => {
  mode = info.mode;
  $("name").textContent = info.name;
  $("model").textContent = info.model;
  $("read").hidden = mode !== "chat";
  if (mode === "chat")
    window.voice.request("voices").then((result) => {
      if (!result.voices) return;
      for (const item of result.voices.sort(
        (a, b) =>
          a.language.localeCompare(b.language) || a.name.localeCompare(b.name),
      ))
        $("voices").append(
          new Option(item.name + " · " + item.language, item.id),
        );
      if (result.voices.some((v) => v.id === result.selected))
        $("voices").value = result.selected;
      $("voices").onchange = async () => {
        const { error } = await window.voice.request("select", {
          id: $("voices").value,
        });
        if (error) failure(error);
      };
    });
  $("title").textContent = mode === "chat" ? "Voice chat" : "Voice input";
  submit.textContent = mode === "chat" ? "Send" : "Add to message";
  field.focus();
});
