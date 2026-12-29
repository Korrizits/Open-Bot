"use strict";
const { ipcRenderer, contextBridge } = require("electron");
contextBridge.exposeInMainWorld("voice", {
  request: (action, data) => ipcRenderer.invoke("voice:request", action, data),
  events: (listener) => {
    ipcRenderer.on("voice:event", (_, event) => listener(event));
  },
});
