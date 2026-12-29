// This runs in Electron's isolated preload world. Only a model label and status
// are shared with the conversation. Credentials stay in a separate window.
(() => {
  const { ipcRenderer } = require("electron");
  let snapshot = {};
  let button, stop, bar, banner, hideTimer;
  function render() {
    if (!bar) return;
    const label = snapshot.model || "Models";
    button.textContent = label + "  ⌄";
    button.title = "Choose model · " + label + " (⇧⌘M)";
    stop.hidden = !snapshot.busy;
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
  const voiceSelector =
    'button[aria-label="Start voice input"],button[aria-label="Start voice chat"]';
  // The desktop composer starts push-to-talk on pointer down. Keep native
  // button focus and clicks, but never start the hosted recorder.
  for (const name of [
    "pointerdown",
    "pointerup",
    "mousedown",
    "mouseup",
    "touchstart",
    "touchend",
    "keydown",
    "keyup",
  ])
    addEventListener(
      name,
      (event) => {
        if (event.target.closest?.(voiceSelector))
          event.stopImmediatePropagation();
      },
      true,
    );
  addEventListener(
    "click",
    (event) => {
      if (
        event.isTrusted &&
        event.target.closest?.(
          'button[aria-label="Wake computer"],button[aria-label="Private browser"]',
        )
      ) {
        event.preventDefault();
        event.stopImmediatePropagation();
        ipcRenderer.send("openbot:browser");
        return;
      }
      const voice = event.target.closest?.(voiceSelector);
      if (event.isTrusted && voice) {
        event.preventDefault();
        event.stopImmediatePropagation();
        ipcRenderer.send(
          "openbot:voice",
          voice.getAttribute("aria-label").endsWith("chat") ? "chat" : "input",
        );
        return;
      }
      if (
        !event.isTrusted ||
        !event.target.closest?.(
          'button[aria-label="Connect models"],button[aria-label="Connect apps"]',
        )
      )
        return;
      event.preventDefault();
      event.stopImmediatePropagation();
      ipcRenderer.send("openbot:settings");
    },
    true,
  );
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
        for (const open of document.querySelectorAll(
          'button[aria-label="Wake computer"]',
        )) {
          open.setAttribute("aria-label", "Private browser");
          open.title = "Open a private browser for this bot";
          for (const el of [open, ...open.querySelectorAll("*")])
            for (const child of el.childNodes)
              if (
                child.nodeType === Node.TEXT_NODE &&
                /^Wake( computer)?$/.test(child.textContent.trim())
              )
                child.textContent = "Browse";
        }
        const connect = document.querySelector(
          'button[aria-label="Connect apps"]',
        );
        if (connect) {
          connect.setAttribute("aria-label", "Connect models");
          connect.title = "Connect models";
          for (const el of [connect, ...connect.querySelectorAll("*")])
            for (const child of el.childNodes)
              if (
                child.nodeType === Node.TEXT_NODE &&
                child.textContent.trim() === "Connect apps"
              )
                child.textContent = "Connect models";
        }
        const header = document.querySelector(
          '[aria-label="View conversation details"]',
        );
        const side = [
          ...document.querySelectorAll(
            'button[aria-label="Bot settings"],button[aria-label="Close"]',
          ),
        ]
          .map((b) => b.getBoundingClientRect())
          .find(
            (r) =>
              r.y >= 0 &&
              r.y < 40 &&
              r.width > 0 &&
              r.x > innerWidth - 125 &&
              r.x < innerWidth,
          );
        const space = side ? innerWidth - 334 : innerWidth - 18;
        const width =
          space -
          (header?.getBoundingClientRect().right ?? innerWidth / 2) -
          12;
        bar.hidden =
          width < 85 || !!document.querySelector('[aria-modal="true"]');
        bar.style.display = bar.hidden ? "none" : "flex";
        bar.style.right = innerWidth - space + "px";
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
      });
      addEventListener("resize", schedule);
      render();
      schedule();
      ipcRenderer.send("openbot:ready");
    },
    { once: true },
  );
})();
