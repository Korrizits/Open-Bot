"use strict";
const $ = (id) => document.getElementById(id);
let state,
  presets,
  accounts,
  account,
  pendingLogin,
  current = null,
  working = false,
  revision = 0;
function status(text = "", bad = false) {
  $("status").textContent = text;
  $("status").classList.toggle("bad", bad);
}
function provider(m) {
  if (m.provider && Object.hasOwn(presets, m.provider)) return m.provider;
  return (
    Object.keys(presets).find(
      (k) => presets[k][1] === m.base && presets[k][2] === m.protocol,
    ) || "custom"
  );
}
function updateLocation() {
  const [, template, , options] = presets[$("provider").value];
  const location = $("location").value.trim().toLowerCase();
  const valid = new RegExp("^(?:" + options.pattern + ")$").test(location);
  $("location").setCustomValidity(
    valid ? "" : "Enter " + options.label + ". Example: " + options.example,
  );
  $("base").value = valid ? template.replace("{location}", location) : "";
}
function configureProvider(k, location) {
  const [, , , options = {}] = presets[k];
  $("locationLine").hidden = !options.pattern;
  $("locationLabel").textContent = options.label || "";
  $("location").disabled = !options.pattern;
  $("location").value = location ?? options.initial ?? "";
  $("location").placeholder = options.example || "";
  $("base").readOnly = !!options.pattern;
  $("discover").hidden = !!options.manual;
  $("model").placeholder = options.manual
    ? "Enter an exact model ID"
    : "Type an ID or fetch models";
  if (options.pattern) updateLocation();
}
const builtIn = (id) => id === "apple" || id === "qwen";
function list() {
  const rows = state.models.map((m) => {
    const button = document.createElement("button");
    button.className = "model";
    button.setAttribute("aria-current", m.id === current);
    const badge = document.createElement("span");
    badge.className = "badge";
    badge.textContent =
      m.id === "apple" ? "✳" : m.name.slice(0, 1).toUpperCase();
    const desc = document.createElement("div");
    const title = document.createElement("b"),
      detail = document.createElement("small");
    title.textContent = m.name;
    const flags = [];
    if (m.id === state.defaultId) flags.push("Default");
    if (m.id === state.override) flags.push("This bot");
    detail.textContent =
      flags.join(" · ") ||
      (builtIn(m.id)
        ? "On-device"
        : m.provider === "account"
          ? "Provider account"
          : new URL(m.base).host);
    desc.append(title, detail);
    button.append(badge, desc);
    button.title = m.name;
    button.onclick = () => edit(m.id);
    return button;
  });
  $("list").replaceChildren(...rows);
}
function scopes() {
  const options = [];
  if (state.bot && !state.group)
    options.push(new Option("Only " + state.bot, "bot"));
  options.push(new Option("Workspace default", "default"));
  if (!builtIn(current))
    options.push(new Option("Save without selecting", "none"));
  $("scope").replaceChildren(...options);
  if (
    (!state.models.length && state.windows) ||
    (current === state.defaultId && !state.override)
  )
    $("scope").value = "default";
  if (current && current === state.override) $("scope").value = "bot";
}
function imageOptions() {
  $("imageOptions").hidden = !["chat", "responses"].includes(
    $("protocol").value,
  );
}
$("protocol").onchange = () => {
  $("provider").value = "custom";
  configureProvider("custom");
  clearEndpoint();
  imageOptions();
};
function cancelLogin() {
  if (!pendingLogin && !account) return;
  window.models
    .request("loginCancel", { account: pendingLogin })
    .catch(() => {});
  pendingLogin = null;
  $("loginCode").textContent = "";
}
function showAccount(key, ids) {
  account = key;
  $("connections").hidden = $("signingIn").hidden = $("editor").hidden = true;
  $("account").hidden = $("actions").hidden = false;
  $("accountTitle").textContent = accounts[key] || "Provider account";
  $("accountModel").replaceChildren(...ids.map((id) => new Option(id, id)));
  $("accountRefresh").hidden = !current || !Object.hasOwn(accounts, key);
  $("reconnect").disabled = !Object.hasOwn(accounts, key);
  $("save").textContent = "Save model";
}
async function signIn(key) {
  if (working || pendingLogin) return;
  const token = ++revision;
  pendingLogin = key;
  $("loginError").hidden =
    $("connections").hidden =
    $("actions").hidden =
    $("account").hidden =
      true;
  $("signingIn").hidden = false;
  $("loginHeading").textContent = "Sign in with " + accounts[key];
  $("loginHelp").textContent = "Opening your browser…";
  $("loginCode").hidden = true;
  try {
    let action = "login";
    while (token === revision) {
      const reply = await window.models.request(action, { account: key });
      if (token !== revision) return;
      if (reply.error) throw Error(reply.error);
      if (!reply.pending) {
        if (!reply.ids?.length)
          throw Error(
            "This account has no available models. Check your plan or try a different account.",
          );
        pendingLogin = null;
        $("loginCode").textContent = "";
        showAccount(key, reply.ids);
        status("Signed in. Choose a model and save it to start chatting.");
        $("accountModel").focus();
        return;
      }
      $("loginHelp").textContent = reply.code
        ? "Enter this one-time code in your browser, then return here."
        : "Complete sign-in in your browser, then return here.";
      $("loginCode").hidden = !reply.code;
      $("loginCode").textContent = reply.code || "";
      await new Promise((resolve) => setTimeout(resolve, 1000));
      action = "loginStatus";
    }
  } catch (error) {
    if (token !== revision) return;
    edit(current);
    $("loginError").textContent = error.message;
    $("loginError").hidden = false;
  }
}
$("cancelLogin").onclick = () => edit(current);
$("manual").onclick = () => edit(null, true);
$("reconnect").onclick = () => signIn(account);
$("accountRefresh").onclick = () => run("list");
function edit(id, manual = false) {
  cancelLogin();
  account = null;
  for (const item of document.querySelectorAll("[data-page]"))
    item.removeAttribute("aria-current");
  $("workspace").hidden = true;
  $("modelPage").hidden = false;
  current = id;
  revision++;
  working = false;
  const m = state.models.find((m) => m.id === id),
    device = builtIn(id);
  if (id === "qwen") {
    $("deviceName").textContent = m.name;
    $("deviceSummary").textContent =
      "Run Qwen offline on this PC. No API key or separate server is required.";
    $("deviceLabel").textContent = "Small text model";
    $("deviceDetails").textContent =
      "Best for short prompts and simple tasks. Check important answers. For images, longer documents or complex reasoning, connect a larger model.";
  }
  const choosing = !m && !manual && Object.keys(accounts).length > 0;
  $("loginError").hidden = $("signingIn").hidden = $("account").hidden = true;
  $("connections").hidden = !choosing;
  $("actions").hidden = choosing;
  $("device").hidden = !device;
  $("editor").hidden = device || choosing;
  $("remove").hidden = device || !m;
  $("test").hidden = device;
  $("heading").textContent = m ? "Edit model" : "Connect a model";
  $("new").setAttribute("aria-pressed", !id);
  $("save").textContent = device ? "Use model" : "Save model";
  $("clearLine").hidden = !m?.keyed;
  $("clearKey").checked = false;
  $("keyNote").textContent = m?.keyed
    ? "Leave blank to keep the saved key"
    : "Optional for local servers";
  $("key").value = "";
  $("key").placeholder = m?.keyed
    ? "••••••••••••"
    : state.windows
      ? "Protected by Windows"
      : "Protected by macOS Keychain";
  $("notice").hidden = device;
  $("catalog").replaceChildren();
  $("choose").hidden = true;
  if (m?.provider === "account") {
    showAccount(new URL(m.base).hostname.split(".")[0], [m.model]);
  } else if (!device && !choosing) {
    const k = m ? provider(m) : "openai";
    $("provider").value = k;
    $("protocol").value = m?.protocol ?? presets[k][2];
    $("base").value = m?.base ?? presets[k][1];
    configureProvider(k, m?.location);
    $("model").value = m?.model ?? "";
    $("name").value = m?.name ?? "";
    $("imageModel").value = m?.imageModel || "";
    $("imageOptions").open = false;
    imageOptions();
    $("stream").checked = m?.stream ?? true;
    $("images").checked = !!m?.images;
  }
  scopes();
  list();
  status();
  busy(false);
  document.querySelector("main").scrollTop = 0;
}
function busy(value) {
  working = value;
  for (const id of [
    "test",
    "save",
    "discover",
    "remove",
    "accountModel",
    "accountRefresh",
  ])
    $(id).disabled = value;
}
function input() {
  const r = {
    id: current,
    botId: $("scope").value === "bot" ? state.selected : null,
    scope: $("scope").value,
  };
  if (builtIn(current)) return r;
  if (account) {
    const model = $("accountModel").value;
    return {
      ...r,
      provider: "account",
      base: "https://" + account + ".openbot.invalid/v1",
      protocol: "chat",
      name: (accounts[account] || "Account") + " · " + model,
      model,
    };
  }
  r.provider = $("provider").value;
  r.location = $("location").value.trim().toLowerCase();
  for (const id of ["name", "base", "model", "imageModel", "key", "protocol"])
    r[id] = $(id).value.trim();
  for (const id of ["clearKey", "stream", "images"]) r[id] = $(id).checked;
  return r;
}
async function run(action) {
  if (working) return;
  const r = input();
  if (action === "save" && builtIn(current)) action = "pick";
  if (
    action === "delete" &&
    !confirm(
      account
        ? "Remove this model? Removing the last model for this account also signs you out on this computer. Chats will be kept."
        : "Remove this model and its saved key? Pending replies using this connection will stop. Chats will be kept. Affected bots will return to the built-in default or ask you to select a model.",
    )
  )
    return;
  if (
    !builtIn(current) &&
    !account &&
    (action === "test" || action === "save") &&
    !$("editor").reportValidity()
  )
    return;
  const token = ++revision;
  busy(true);
  status(
    { list: "Loading models…", test: "Waiting for a reply…", save: "Saving…" }[
      action
    ] || "",
  );
  try {
    const reply = await window.models.request(action, r);
    if (token !== revision) return;
    if (reply.error) throw Error(reply.error);
    if (reply.state) state = reply.state;
    if (action === "list" && account) {
      const ids = [...new Set([r.model, ...reply.ids])];
      showAccount(account, ids);
      $("accountModel").focus();
      status("Models loaded. Choose a model and save your changes.");
    } else if (action === "list") {
      $("catalog").replaceChildren(
        ...reply.ids.map((id) => new Option(id, id)),
      );
      $("model").focus();
      $("choose").replaceChildren(
        new Option("Choose from " + reply.ids.length + " models…", ""),
        ...reply.ids.map((id) => new Option(id, id)),
      );
      $("choose").hidden = false;
      $("choose").focus();
      status(
        reply.ids.length + " models found. Choose a model or type to filter.",
      );
    } else if (action === "test")
      status("Connected. The model returned a reply.");
    else {
      edit(
        action === "delete"
          ? state.models.find((m) => m.id === state.modelId)?.id || null
          : reply.id || current,
      );
      status(
        action === "delete"
          ? "Model removed."
          : r.scope === "bot"
            ? "Selected for " + state.bot + "."
            : r.scope === "default"
              ? "Workspace default saved."
              : "Model saved.",
      );
    }
  } catch (e) {
    if (token === revision) status(e.message, true);
  } finally {
    if (token === revision) busy(false);
  }
}
$("choose").onchange = () => {
  if ($("choose").value) {
    $("model").value = $("choose").value;
    $("choose").hidden = true;
    status();
  }
};
$("new").onclick = () => edit(null);
$("save").onclick = () => run("save");
$("test").onclick = () => run("test");
$("remove").onclick = () => run("delete");
$("discover").onclick = () => run("list");
$("editor").onsubmit = (e) => {
  e.preventDefault();
  run("save");
};
$("editor").oninput = () => {
  revision++;
  busy(false);
  status();
};
$("provider").onchange = () => {
  const [, base, format] = presets[$("provider").value];
  $("base").value = base;
  $("protocol").value = format;
  configureProvider($("provider").value);
  imageOptions();
  clearEndpoint();
  $("model").value = "";
};
$("clearKey").onchange = () => {
  if ($("clearKey").checked) $("key").value = "";
};
$("key").oninput = () => {
  $("clearKey").checked = false;
};
function clearEndpoint() {
  $("key").value = "";
  $("imageModel").value = "";
  $("catalog").replaceChildren();
  $("choose").hidden = true;
}
$("location").oninput = () => {
  updateLocation();
  clearEndpoint();
};
$("base").oninput = () => {
  $("provider").value = "custom";
  configureProvider("custom");
  clearEndpoint();
};
document.onkeydown = (e) => {
  if (e.key === "Escape") window.close();
};
window.models.request("load").then((data) => {
  state = data.state;
  presets = data.presets;
  accounts = data.accounts || {};
  for (const [key, label] of Object.entries(accounts)) {
    const button = document.createElement("button");
    const badge = document.createElement("span");
    badge.className = "badge";
    badge.setAttribute("aria-hidden", "true");
    badge.textContent = label[0];
    button.append(badge, "Sign in with " + label);
    button.onclick = () => signIn(key);
    $("providers").append(button);
  }
  for (const [k, [name]] of Object.entries(presets).sort((a, b) =>
    a[1][0].localeCompare(b[1][0]),
  ))
    $("provider").append(new Option(name, k));
  showWorkspace(data.page || "models");
  window.models.subscribe((next) => {
    const changed = next.selected !== state.selected || next.bot !== state.bot;
    const routinesChanged =
      JSON.stringify(next.routines) !== JSON.stringify(state.routines);
    state = next;
    list();
    if (changed) {
      scopes();
      if (!$("workspace").hidden && $("workspace").dataset.view !== "group")
        showWorkspace($("workspace").dataset.view);
    } else if (
      routinesChanged &&
      !$("workspace").hidden &&
      $("workspace").dataset.view === "routines" &&
      !$("workspace").dataset.editing
    )
      showWorkspace("routines");
  });
});
