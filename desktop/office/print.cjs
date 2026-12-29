"use strict";
const path = require("node:path");
const { BrowserWindow } = require("electron");
const { protect, isolate, from } = require("../shell.cjs");
async function print(text) {
  if (!text?.trim() || text.length > 250000 || text.split("\n").length > 10000)
    throw Error("Choose a shorter reply for printing.");
  const win = new BrowserWindow({
    show: false,
    skipTaskbar: true,
    focusable: false,
    webPreferences: {
      partition: "openbot-print",
      preload: path.join(__dirname, "preload.cjs"),
      sandbox: true,
      contextIsolation: true,
      nodeIntegration: false,
      webSecurity: true,
      webviewTag: false,
      backgroundThrottling: false,
    },
  });
  protect(win);
  const wc = win.webContents;
  isolate(wc.session, __dirname);
  const ready = Promise.withResolvers();
  const timer = setTimeout(
    () => ready.reject(Error("The PDF took too long to prepare.")),
    45000,
  );
  const fail = () => ready.reject(Error("Couldn’t create the PDF."));
  win.once("closed", fail);
  wc.once("render-process-gone", fail);
  wc.ipc.once("print:ready", (e) => {
    if (!from(win, e)) return fail();
    ready.resolve();
  });
  wc.loadFile(path.join(__dirname, "print.html"))
    .then(() => {
      if (!win.isDestroyed()) wc.send("print:content", text);
    })
    .catch(fail);
  try {
    await ready.promise;
    return await wc.printToPDF({
      preferCSSPageSize: true,
      pageSize: "A4",
      printBackground: true,
    });
  } finally {
    clearTimeout(timer);
    if (!win.isDestroyed()) win.destroy();
  }
}
module.exports = { print };
