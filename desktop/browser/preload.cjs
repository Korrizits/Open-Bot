"use strict";
const { ipcRenderer, contextBridge } = require("electron");
contextBridge.exposeInMainWorld("site", {
  request: (action, data) =>
    ipcRenderer.invoke("browser:request", action, data),
  onState: (listener) => {
    ipcRenderer.on("browser:state", (_, next) => listener(next));
  },
  onLocation: (listener) => {
    ipcRenderer.on("browser:location", () => listener());
  },
});
