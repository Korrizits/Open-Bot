"use strict";
const { contextBridge, ipcRenderer } = require("electron");
contextBridge.exposeInMainWorld("documentInput", {
  read: (callback) =>
    ipcRenderer.once("pdf:input", (_, bytes) => callback(bytes)),
  result: (value) => ipcRenderer.send("pdf:result", value),
});
