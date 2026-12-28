"use strict";
const { ipcRenderer, contextBridge } = require("electron");
contextBridge.exposeInMainWorld("models", {
  request: (action, input) =>
    ipcRenderer.invoke("models:request", action, input),
  onPage: (listener) =>
    ipcRenderer.on("models:page", (_, page) => listener(page)),
  subscribe: (listener) =>
    ipcRenderer.on("models:state", (_, state) => listener(state)),
});
