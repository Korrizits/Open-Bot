import { getDocument, GlobalWorkerOptions } from "./pdf.min.mjs";
GlobalWorkerOptions.workerSrc = new URL(
  "./pdf.worker.min.mjs",
  location.href,
).href;
window.documentInput.read(async (bytes) => {
  let task;
  try {
    task = getDocument({
      data: new Uint8Array(bytes),
      isEvalSupported: false,
      isOffscreenCanvasSupported: false,
      useSystemFonts: false,
      disableFontFace: true,
      disableAutoFetch: true,
      stopAtErrors: true,
      useWasm: false,
      cMapUrl: new URL("./cmaps/", location.href).href,
      cMapPacked: true,
    });
    const pdf = await task.promise;
    if (pdf.numPages > 200)
      return window.documentInput.result({
        problem: "Choose a PDF with at most 200 pages.",
      });
    const pages = [];
    let length = 0;
    const utf8 = new TextEncoder();
    for (let n = 1; n <= pdf.numPages; ++n) {
      const page = await pdf.getPage(n);
      const result = await page.getTextContent();
      const text = result.items
        .map((item) => (item.str ? item.str + (item.hasEOL ? "\n" : " ") : ""))
        .join("")
        .trim();
      length += utf8.encode(text).length + (n === 1 ? 0 : 2);
      if (length > 300000)
        return window.documentInput.result({
          problem: "Choose a PDF containing less than 300 KB of text.",
        });
      pages.push(text);
      page.cleanup();
    }
    const text = pages.join("\n\n").trim();
    window.documentInput.result(
      text
        ? { text }
        : { problem: "No readable text. Choose a searchable PDF." },
    );
  } catch {
    window.documentInput.result({
      problem: "Choose a readable, unlocked PDF.",
    });
  } finally {
    await task?.destroy();
  }
});
