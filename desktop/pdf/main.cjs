"use strict";
const path = require("node:path");
const { BrowserWindow } = require("electron");
const { isolate, protect, from } = require("../shell.cjs");

// Render no document-controlled HTML. The sandbox only receives bytes and
// returns plain text; it has no network, account, file picker or model API.
async function readPDF(root, bytes) {
  const win = new BrowserWindow({
    show: false,
    skipTaskbar: true,
    focusable: false,
    webPreferences: {
      partition: "openbot-pdf",
      preload: path.join(root, "preload.cjs"),
      sandbox: true,
      contextIsolation: true,
      nodeIntegration: false,
      webSecurity: true,
      webviewTag: false,
      backgroundThrottling: false,
    },
  });
  protect(win);
  isolate(win.webContents.session, root);
  const result = Promise.withResolvers();
  const timer = setTimeout(() => result.reject(Error("PDF timed out.")), 30000);
  const wc = win.webContents;
  win.once("closed", () => result.reject(Error("Document closed.")));
  wc.once("render-process-gone", () =>
    result.reject(Error("PDF could not be read.")),
  );
  wc.ipc.once("pdf:result", (e, value) => {
    if (!from(win, e)) return result.reject(Error("Invalid document reader."));
    if (typeof value?.problem === "string")
      return result.resolve({ problem: value.problem.slice(0, 150) });
    if (
      typeof value?.text !== "string" ||
      Buffer.byteLength(value.text) > 300000
    )
      return result.reject(Error("Document is too large."));
    result.resolve({ text: value.text });
  });
  win
    .loadFile(path.join(root, "index.html"))
    .then(() => {
      if (!win.isDestroyed()) wc.send("pdf:input", bytes);
    })
    .catch(result.reject);
  try {
    return await result.promise;
  } finally {
    clearTimeout(timer);
    if (!win.isDestroyed()) win.destroy();
  }
}
function reader(assets) {
  let queue = Promise.resolve();
  return (bytes) => {
    const current = queue.then(() =>
      readPDF(path.join(assets, "Reader"), bytes),
    );
    queue = current.catch(() => {});
    return current;
  };
}
module.exports = { reader };
