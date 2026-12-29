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
  state = next;
  if (changed || document.activeElement !== $("address"))
    $("address").value = next.url;
  $("hint").textContent =
    next.error ||
    (next.loading ? "Opening site…" : "Isolated session for " + next.name);
  $("home").hidden = reviewing || next.visible;
  $("back").disabled = reviewing || !next.back;
  $("forward").disabled = reviewing || !next.forward;
  $("ask").disabled = reviewing || !next.visible || next.loading;
  $("reload").disabled = reviewing || (!next.url && !next.loading);
  $("reload").classList.toggle("loading", next.loading);
  $("reload").title = next.loading ? "Stop loading" : "Reload";
  $("reload").setAttribute("aria-label", $("reload").title);
  $("go").disabled = reviewing;
  $("address").disabled = reviewing;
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
    const { sent } = await request("send", {
      prompt: $("prompt").value,
      text: $("excerpt").value,
    });
    if (sent) done();
  } finally {
    $("send").disabled = false;
  }
};
document.onkeydown = (e) => {
  if (e.key === "Escape" && reviewing) $("cancel").click();
  if (e.key === "l" && e.metaKey) {
    e.preventDefault();
    $("address").select();
  }
};
window.site.onLocation(() => $("address").select());
window.site.onState(update);
request("load");
