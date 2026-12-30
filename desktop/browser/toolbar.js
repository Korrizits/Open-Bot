"use strict";
const $ = (id) => document.getElementById(id);
let state = {},
  timer,
  reviewing = false;
function message(text) {
  clearTimeout(timer);
  $("error").textContent = text || "";
  timer = setTimeout(() => ($("error").textContent = ""), 5000);
  if (text && state.visible) $("address").setCustomValidity(text);
}
function update(next) {
  const changed = next.url !== state.url;
  const ended = !!state.task && !next.task;
  state = next;
  if (ended && reviewing) done();
  const task = next.task;
  const pending = !!task?.pending;
  $("proposal").hidden = !pending;
  $("taskbar").hidden = !task || pending || reviewing;
  if (task) {
    $("counter").textContent = "Source " + task.index + " of " + task.total;
    $("title").textContent = "Let " + next.name + " open this page?";
    $("url").textContent = task.url;
    $("question").textContent = task.question;
    $("takeover").hidden = !next.auto;
    $("activity").textContent = next.auto
      ? "Opening source " + task.index + " for review…"
      : "You’re in control. Choose Ask bot to review this page.";
  }
  $("browse").hidden = !task;
  $("send").textContent =
    task && task.index < task.total
      ? "Keep excerpt and continue"
      : "Send to chat";
  const locked = reviewing || pending;
  $("session").disabled = reviewing || !!task;
  $("session").textContent = next.saved ? "Saved" : "Temporary";
  $("session").title = next.saved
    ? "Clear website data and switch to temporary browsing"
    : "Keep website data for this chat";
  $("saved-warning").hidden = !next.saved;
  $("privacy").textContent = next.saved
    ? "This chat keeps cookies and site storage on this device. Choose Saved to clear them and switch to temporary browsing."
    : "Closing this browser clears its session. Choose Temporary to start saving website data for this chat.";
  if (changed || document.activeElement !== $("address"))
    $("address").value = next.url;
  $("hint").textContent =
    next.error ||
    (next.loading ? "Opening site…" : "Isolated session for " + next.name);
  $("home").hidden = locked || next.visible;
  $("back").disabled = locked || !next.back;
  $("forward").disabled = locked || !next.forward;
  $("ask").disabled = locked || !next.visible || next.loading;
  $("reload").disabled = locked || (!next.url && !next.loading);
  $("reload").classList.toggle("loading", next.loading);
  $("reload").title = next.loading ? "Stop loading" : "Reload";
  $("reload").setAttribute("aria-label", $("reload").title);
  $("go").disabled = locked;
  $("address").disabled = locked;
}
async function request(action, data) {
  message("");
  const result = await window.site.request(action, data);
  if (result.error) {
    message(result.error);
    if (state.visible) {
      $("address").reportValidity();
      $("address").setCustomValidity("");
    }
  }
  if (result.state) update(result.state);
  return result;
}
$("navigation").onsubmit = (e) => {
  e.preventDefault();
  request("navigate", $("address").value);
};
$("address").oninput = () => $("address").setCustomValidity("");
$("back").onclick = () => request("back");
$("session").onclick = () => request("session");
$("forward").onclick = () => request("forward");
$("reload").onclick = () => request(state.loading ? "stop" : "reload");
$("ask").onclick = async () => {
  $("ask").disabled = true;
  const { preview } = await request("preview");
  if (!preview) {
    update(state);
    return;
  }
  reviewing = true;
  $("origin").textContent = "Excerpt from " + preview.origin;
  $("destination").textContent =
    "The question, page origin, excerpt and recent chat history will go to " +
    state.name +
    " using " +
    preview.model +
    ".";
  $("excerpt").value = preview.text;
  $("excerpt").maxLength = preview.limit;
  $("review").hidden = false;
  update(state);
  if (preview.question) $("prompt").value = preview.question;
  $("prompt").select();
};
function done() {
  reviewing = false;
  $("review").hidden = true;
  $("excerpt").value = "";
  $("prompt").value = $("prompt").defaultValue;
  update(state);
}
$("cancel").onclick = async () => {
  await request("cancel");
  done();
};
$("review").onsubmit = async (e) => {
  e.preventDefault();
  $("send").disabled = true;
  try {
    const { sent, next } = await request("send", {
      prompt: $("prompt").value,
      text: $("excerpt").value,
    });
    if (sent || next) done();
  } finally {
    $("send").disabled = false;
  }
};
document.onkeydown = (e) => {
  if (e.key === "Escape" && reviewing) $("cancel").click();
  if (e.key === "l" && (e.metaKey || e.ctrlKey)) {
    e.preventDefault();
    $("address").select();
  }
};
$("approve").onclick = () => request("approve", { id: state.task?.id });
$("end").onclick = $("decline").onclick = () => request("cancel");
$("takeover").onclick = () => request("takeover");
$("browse").onclick = async () => {
  await request("takeover");
  done();
};
window.site.onReview((id) => {
  if (state.task?.id === id && !reviewing) $("ask").click();
});
window.site.onLocation(() => $("address").select());
window.site.onState(update);
request("load");
