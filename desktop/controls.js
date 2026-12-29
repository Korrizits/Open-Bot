// This runs in Electron's isolated preload world. Only a model label and status
// are shared with the conversation. Credentials stay in a separate window.
(() => {
  const { ipcRenderer } = require("electron");
  let snapshot = {};
  let button, stop, bar, banner, hideTimer, layout;
  function render() {
    if (!bar) return;
    const label = snapshot.model || "Models";
    button.textContent = label + "  ⌄";
    button.title =
      "Choose model · " +
      label +
      (process.platform === "win32" ? " (Ctrl+Shift+M)" : " (⇧⌘M)");
    stop.hidden = !snapshot.busy;
    layout?.();
  }
  function toast(message) {
    if (!banner) return;
    clearTimeout(hideTimer);
    banner.textContent = message;
    banner.hidden = false;
    hideTimer = setTimeout(() => (banner.hidden = true), 5000);
  }
  ipcRenderer.on("openbot:state", (_, s) => {
    snapshot = s;
    render();
  });
  ipcRenderer.on("openbot:toast", (_, message) => toast(message));
  ipcRenderer.on("openbot:new", () =>
    document.querySelector('button[aria-label="New Bot"]')?.click(),
  );
  ipcRenderer.on("openbot:dictation", (_, text) => {
    const field = [...document.querySelectorAll('[aria-label="Prompt"]')].find(
      (el) => el.offsetWidth,
    );
    if (!field) return toast("Open a chat to dictate a message.");
    field.focus();
    const selection = getSelection();
    if (!field.contains(selection.anchorNode)) {
      selection.selectAllChildren(field);
      selection.collapseToEnd();
    }
    if (!document.execCommand("insertText", false, text))
      toast("Couldn’t put the transcript in the composer.");
  });
  // Keep the renderer's native controls and layout. Only map workspace actions
  // that have local implementations. Do not match arbitrary transcript text.
  const actions = new WeakMap();
  // The normal client commits pins to an account service. Save the ordered
  // tiles only after a user pin or drag, never during hydration or search.
  function pinnedIds() {
    return [...document.querySelectorAll("[data-pinned-tile-agent]")]
      .map((el) => el.dataset.pinnedTileAgent)
      .filter(Boolean);
  }
  let dragPins, pinObserver, pinTimeout;
  const stopObservingPins = () => {
    pinObserver?.disconnect();
    pinObserver = null;
    clearTimeout(pinTimeout);
  };
  const recordPins = (before) => {
    if (!before) return;
    // Unpinning leaves the old tile mounted while it animates out. Wait for
    // the order to actually change, including when motion is disabled.
    stopObservingPins();
    const changed = () => {
      const after = pinnedIds();
      if (JSON.stringify(before) === JSON.stringify(after)) return;
      stopObservingPins();
      ipcRenderer.send("openbot:pins", after);
    };
    pinObserver = new MutationObserver(changed);
    pinObserver.observe(document.body, {
      subtree: true,
      childList: true,
      attributeFilter: ["data-pinned-tile-agent"],
    });
    pinTimeout = setTimeout(stopObservingPins, 1500);
    changed();
  };
  for (const name of ["pointerdown", "keydown", "click"]) {
    addEventListener(
      name,
      (e) => {
        if (
          !e.isTrusted ||
          (name === "keydown" && !["Enter", " "].includes(e.key))
        )
          return;
        const item = e.target.closest?.('[role="menuitem"]');
        if (
          item &&
          ["Pin", "Unpin", "Hide from sidebar"].includes(
            item.textContent.trim(),
          )
        )
          recordPins(pinnedIds());
        if (
          name === "pointerdown" &&
          e.button === 0 &&
          e.target.closest?.(".sand-agent-item")
        )
          dragPins = { ids: pinnedIds(), x: e.clientX, y: e.clientY };
      },
      true,
    );
  }
  addEventListener(
    "pointerup",
    (e) => {
      if (
        dragPins &&
        Math.hypot(e.clientX - dragPins.x, e.clientY - dragPins.y) > 5
      )
        recordPins(dragPins.ids);
      dragPins = null;
    },
    true,
  );
  addEventListener(
    "pointercancel",
    () => {
      dragPins = null;
    },
    true,
  );
  const voiceSelector =
    'button[aria-label="Start voice input"],button[aria-label="Start voice chat"]';
  const replaceLabel = (el, source, replacement) => {
    const walk = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
    while (walk.nextNode()) {
      const node = walk.currentNode;
      if (node.textContent.trim() === source) node.textContent = replacement;
    }
  };
  function connect(el, action, title) {
    if (!el || actions.has(el)) return;
    actions.set(el, action);
    el.setAttribute("data-openbot-control", "");
    el.setAttribute("aria-label", title);
    el.title = title;
  }
  function adapt() {
    for (const button of document.querySelectorAll(
      "button.sand-settings-nav__item",
    )) {
      if (actions.has(button)) continue;
      const old = button.ariaLabel;
      const next = new Map([
        ["Account", ["Models", "settings"]],
        ["Vault", ["Routines", "routines"]],
        ["Permissions", ["Privacy & data", "privacy"]],
      ]).get(old);
      if (!next) continue;
      replaceLabel(button, old, next[0]);
      connect(button, next[1], next[0]);
    }
    for (const row of document.querySelectorAll(".sand-settings-row")) {
      const text = row.textContent.trim();
      if (
        text.startsWith("Exit computer viewer") ||
        text.startsWith("Language")
      ) {
        row.style.setProperty("display", "none", "important");
      } else if (text.startsWith("Microphone")) {
        const button = row.querySelector("button");
        if (button && !actions.has(button)) {
          replaceLabel(row, "Microphone", "Voice input");
          replaceLabel(button, button.textContent.trim(), "Dictate…");
          connect(button, "input", "Voice input");
        }
      } else if (text.startsWith("Import memory from another AI assistant")) {
        replaceLabel(
          row,
          "Import memory from another AI assistant",
          "Instructions for this bot",
        );
        replaceLabel(row, "Import", "Edit…");
        connect(
          row.querySelector("button"),
          "instructions",
          "Edit instructions",
        );
      } else if (
        text.startsWith("Reset computer") ||
        text.startsWith("Update computer")
      ) {
        row
          .closest("section")
          ?.style.setProperty("display", "none", "important");
      } else if (
        text.startsWith("Version ") &&
        text.includes("Check for updates")
      ) {
        const button = [...row.querySelectorAll("button")].find(
          (b) => b.textContent.trim() === "Check for updates",
        );
        replaceLabel(
          row,
          "Updates come from the system package manager. A new release can take a day to appear there.",
          "Check for a newer Open Bot release or Grok Bot interface.",
        );
        connect(button, "updates", "Check for updates");
      }
    }
    for (const open of document.querySelectorAll(
      'button[aria-label="Wake computer"]',
    )) {
      connect(open, "browser", "Private browser");
      const card = open.parentElement;
      if (card)
        replaceLabel(card, "Computer is asleep", "Open private browser");
    }
    for (const button of document.querySelectorAll(
      'button[aria-label="Connect apps"]',
    )) {
      connect(button, "settings", "Connect models");
      replaceLabel(button, "Connect apps", "Connect models");
    }
    for (const title of document.querySelectorAll(
      '[data-sand-empty-state="title"]',
    )) {
      if (title.textContent !== "Ask in chat to set a routine") continue;
      title.textContent = "Create a routine…";
      title.role = "button";
      title.tabIndex = 0;
      title.style.cursor = "pointer";
      connect(title, "routines", "Create a routine");
    }
    for (const button of document.querySelectorAll(
      'button[aria-labelledby][aria-haspopup="dialog"][title]',
    )) {
      const label = document.getElementById(
        button.getAttribute("aria-labelledby"),
      );
      if (label?.textContent?.trim() !== "Voice" || actions.has(button))
        continue;
      replaceLabel(
        button,
        button.title,
        process.platform === "win32" ? "Windows voice" : "Mac voice",
      );
      connect(button, "chat", "Voice settings");
    }
    for (const menu of document.querySelectorAll('[role="menu"]')) {
      if (
        !menu.textContent.includes("Sign out") ||
        !menu.textContent.includes("Add account")
      )
        continue;
      for (const item of menu.querySelectorAll('[role="menuitem"]')) {
        const old = item.textContent.trim();
        const next = new Map([
          ["Get the mobile app", ["Private browser", "browser"]],
          ["Add account", ["Bot instructions", "instructions"]],
          ["Sign out", ["Hide Open Bot", "hide"]],
        ]).get(old);
        if (!next) continue;
        replaceLabel(item, old, next[0]);
        connect(item, next[1], next[0]);
      }
    }
  }
  // The native recorder starts on pointer down. Preserve button focus and
  // never start cloud recording or sign-in before the click reaches us.
  const target = (event) =>
    event.target.closest?.("[data-openbot-control]," + voiceSelector);
  function activate(el) {
    if (el.closest('[role="menu"]'))
      el.dispatchEvent(
        new KeyboardEvent("keydown", {
          key: "Escape",
          bubbles: true,
          cancelable: true,
        }),
      );
    const key =
      actions.get(el) ?? (el.ariaLabel?.endsWith("chat") ? "chat" : "input");
    if (key === "chat" || key === "input")
      ipcRenderer.send("openbot:voice", key);
    else ipcRenderer.send("openbot:" + key);
  }
  for (const name of [
    "pointerdown",
    "pointerup",
    "mousedown",
    "mouseup",
    "touchstart",
    "touchend",
    "keydown",
    "keyup",
    "click",
  ]) {
    addEventListener(
      name,
      (event) => {
        if (!event.isTrusted) return;
        const element = target(event);
        if (!element) return;
        const keyEvent = name === "keydown" || name === "keyup";
        if (keyEvent && ![" ", "Enter"].includes(event.key)) return;
        event.stopImmediatePropagation();
        if (name === "click" || keyEvent) event.preventDefault();
        if (name === "click" || (name === "keydown" && !event.repeat))
          activate(element);
      },
      true,
    );
  }
  addEventListener(
    "DOMContentLoaded",
    () => {
      const root = document.createElement("div");
      root.id = "openbot-controls";
      document.body.append(root);
      const dom = root.attachShadow({ mode: "closed" });
      dom.innerHTML =
        '<style>:host{font:13px -apple-system,system-ui;--base:#fff;--fg:#252525;--line:#0001;--hover:#f2f2f2} :host-context([data-theme$=dark]){--base:#252525;--fg:#eee;--line:#ffffff19;--hover:#333} nav{display:flex;gap:7px;position:fixed;right:18px;top:14px;z-index:40;-webkit-app-region:no-drag}button,output{border:1px solid var(--line);background:var(--base);color:var(--fg);padding:0 14px;box-shadow:0 2px 8px #00000009,0 1px 2px #00000007;border-radius:22px;font:inherit;font-weight:500;height:33px;max-width:clamp(112px,16vw,230px);white-space:nowrap;overflow:hidden;text-overflow:ellipsis;cursor:pointer}button:hover{background:var(--hover)}button:focus-visible{outline:2px solid #3384ed}output{position:fixed;z-index:99999;bottom:96px;left:50%;transform:translateX(-50%);max-width:min(560px,70vw);height:auto;line-height:1.45;padding:12px 18px;white-space:normal;cursor:default}button[hidden],output[hidden]{display:none}</style><nav><button hidden aria-label="Stop reply">◼  Stop</button><button aria-label="Choose model"></button></nav><output hidden aria-live="polite"></output>';
      bar = dom.querySelector("nav");
      [stop, button] = dom.querySelectorAll("button");
      banner = dom.querySelector("output");
      button.onclick = () => ipcRenderer.send("openbot:menu");
      stop.onclick = () => ipcRenderer.send("openbot:stop");
      let queued = false;
      function place() {
        queued = false;
        adapt();
        const header = document.querySelector(
          '[aria-label="View conversation details"]',
        );
        const side =
          document.querySelector(".sand-info-pane:not([inert])")?.offsetWidth ??
          0;
        const space = innerWidth - (side ? side + 14 : 18);
        const width =
          space -
          (header?.getBoundingClientRect().right ?? innerWidth / 2) -
          12;
        bar.hidden =
          width < 85 || !!document.querySelector('[aria-modal="true"]');
        bar.style.display = bar.hidden ? "none" : "flex";
        bar.style.right = innerWidth - space + "px";
        button.hidden = !stop.hidden && width < 170;
        button.style.maxWidth =
          Math.min(230, Math.max(80, width - (stop.hidden ? 0 : 80))) + "px";
      }
      function schedule() {
        if (!queued) {
          queued = true;
          requestAnimationFrame(place);
        }
      }
      new MutationObserver(schedule).observe(document.body, {
        childList: true,
        subtree: true,
        attributeFilter: ["inert", "aria-modal"],
      });
      addEventListener("resize", schedule);
      addEventListener("transitionend", schedule);
      layout = schedule;
      render();
      schedule();
      ipcRenderer.send("openbot:ready");
    },
    { once: true },
  );
})();
