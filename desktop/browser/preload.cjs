"use strict";
const { ipcRenderer, contextBridge } = require("electron");
contextBridge.exposeInMainWorld("site", {
  request: (action, data) =>
    ipcRenderer.invoke("browser:request", action, data),
  onState: (listener) => {
    ipcRenderer.on("browser:state", (_, next) => listener(next));
  },
  onReview: (listener) =>
    ipcRenderer.on("browser:review", (_, id) => listener(id)),
  onLocation: (listener) => {
    ipcRenderer.on("browser:location", () => listener());
  },
});
