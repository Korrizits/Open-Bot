"use strict";
const { ipcRenderer } = require("electron");
ipcRenderer.once("print:content", async (_, text) => {
  const main = document.querySelector("main");
  for (const line of text.split(/\r?\n/)) {
    const title = line.match(/^(#{1,4})\s+(.+)/);
    const p = document.createElement(title ? "h" + title[1].length : "p");
    const value = title ? title[2] : line;
    value.split(/(\*\*[^*]+\*\*)/g).forEach((s, i) => {
      if (i % 2) {
        const bold = document.createElement("strong");
        bold.textContent = s.slice(2, -2);
        p.append(bold);
      } else p.append(document.createTextNode(s));
    });
    if (!line) p.append(document.createElement("br"));
    main.append(p);
  }
  await document.fonts.ready;
  ipcRenderer.send("print:ready");
});
