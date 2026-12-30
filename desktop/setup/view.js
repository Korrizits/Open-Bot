"use strict";
const $ = (id) => document.getElementById(id);
const bar = document.querySelector("progress");
const request = window.setup.request;
function message(value) {
  $("message").textContent = value || "";
  $("message").hidden = !value;
}
function status({ label, percent }) {
  $("phase").textContent =
    label + (percent != null ? " · " + percent + "%" : "");
  if (percent == null) bar.removeAttribute("value");
  else bar.value = percent;
}
async function start(action) {
  message(null);
  $("choices").hidden = true;
  $("working").hidden = false;
  $("terms").disabled = true;
  status({
    label: action === "local" ? "Choose your copy" : "Starting download",
  });
  const result = await request(action).catch(() => ({
    error: "Setup failed. Try again.",
  }));
  if (result?.ok) {
    status({ label: "Opening Open Bot" });
    return;
  }
  $("choices").hidden = false;
  $("working").hidden = true;
  $("terms").disabled = false;
  message(result?.error);
}
window.setup.progress(status);
$("cancel").onclick = () => {
  request("cancel");
  status({ label: "Canceling…" });
};
$("terms").onclick = () => request("terms");
request("load").then((data) => {
  $("explain").textContent =
    `To get started, Open Bot will download Grok Bot ${data.version} (${data.size} MB) from downloads.cursor.com. ` +
    "It verifies the download and keeps only the interface files.";
  $("local").title = data.windows
    ? "Choose the Grok Bot installer or app.asar file"
    : "Choose the Grok Bot app or disk image";
  for (const key of ["download", "local"]) {
    $(key).disabled = false;
    $(key).onclick = () => start(key);
  }
  if (data.invalid)
    message(
      "The saved interface couldn’t be verified. Choose a fresh copy to continue. Your chats are safe.",
    );
});
