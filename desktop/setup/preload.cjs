"use strict";
const { contextBridge, ipcRenderer } = require("electron");
contextBridge.exposeInMainWorld("setup", {
  request: (action) => ipcRenderer.invoke("setup:request", action),
  progress: (listener) =>
    ipcRenderer.on("setup:progress", (_, value) => listener(value)),
});
