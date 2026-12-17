import { invoke } from "@tauri-apps/api/core";
import { PDFDocument, rgb, degrees } from "pdf-lib";
import * as pdfjsLib from "pdfjs-dist";
import pdfWorkerUrl from "pdfjs-dist/build/pdf.worker.min.mjs?url";

pdfjsLib.GlobalWorkerOptions.workerSrc = pdfWorkerUrl;

type PdfTool = "select" | "move" | "text" | "note" | "pen" | "box" | "oval" | "check" | "date" | "sign" | "erase";

interface Mark {
  id: string;
  pageIndex: number;
  kind: Exclude<PdfTool, "select" | "move" | "erase">;
  x: number; // normalized 0..1
  y: number;
  w: number;
  h: number;
  color: string;
  thickness: number;
  text?: string;
  points?: Array<{ x: number; y: number }>;
  sigDataUrl?: string;
}

export async function mountPdfStudio(
  container: HTMLElement,
  filePath: string,
  toDownloads: boolean,
  onSaved: (outPath: string) => void,
  onClose: () => void,
) {
  const fileName = filePath.split(/[\\/]/).pop() ?? "Document.pdf";
  const b64 = await invoke<string>("read_file_base64", { path: filePath });
  const rawBytes = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
  const pdfDoc = await PDFDocument.load(rawBytes, { ignoreEncryption: true });
  const pdfJsDoc = await pdfjsLib.getDocument({ data: rawBytes.slice() }).promise;

  let pageIndex = 0;
  let zoom = 1.15;
  let tool: PdfTool = "select";
  let inkColor = "#111111";
  let thickness = 2;
  let marks: Mark[] = [];
  let signatureDataUrl: string | null = null;
  let showPages = true;

  container.innerHTML = `
    <div class="side-panel">
      <div class="panel-header">
        <button class="btn" id="pdf-toggle-side">Pages</button>
        <span class="panel-title">${fileName}</span>
        <div class="spacer"></div>
        <button class="btn" id="pdf-rot-l">↺ 90°</button>
        <button class="btn" id="pdf-rot-r">↻ 90°</button>
        <button class="btn" id="pdf-del-pg">Delete Page</button>
        <input type="color" id="pdf-color" value="#111111" style="width:28px;height:26px;border:none;background:none;cursor:pointer" />
        <button class="btn" id="pdf-clear-sig">Clear Sig</button>
        <button class="btn" id="pdf-cancel">Cancel</button>
        <button class="btn btn-mint" id="pdf-save">Save Copy</button>
      </div>
      <div class="pdf-layout">
        <div class="pdf-sidebar" id="pdf-thumbs"></div>
        <div class="studio-canvas-area" id="pdf-stage" style="overflow:auto;align-items:flex-start;padding:18px">
          <div style="position:relative;margin:0 auto;box-shadow:0 12px 32px rgba(0,0,0,0.55)">
            <canvas id="pdf-page-canvas" style="display:block;background:#fff"></canvas>
            <canvas id="pdf-mark-canvas" style="position:absolute;inset:0;cursor:crosshair"></canvas>
          </div>
        </div>
        <div class="pdf-rail" id="pdf-rail">
          ${(
            [
              ["select", "Select"], ["move", "Move"], ["text", "Text"], ["note", "Note"],
              ["pen", "Draw"], ["box", "Box"], ["oval", "Oval"], ["check", "Check"],
              ["date", "Date"], ["sign", "Sign"], ["erase", "Erase"],
            ] as Array<[PdfTool, string]>
          )
            .map(([id, label]) => `<button class="pdf-tool-btn ${id === tool ? "active" : ""}" data-tool="${id}">${label}</button>`)
            .join("")}
        </div>
      </div>
      <div class="studio-toolbar" style="justify-content:space-between;padding:6px 16px">
        <div style="display:flex;gap:8px;align-items:center">
          <button class="btn" id="pdf-prev">‹</button>
          <span class="muted" id="pdf-pg-lbl">Page 1 of ${pdfJsDoc.numPages}</span>
          <button class="btn" id="pdf-next">›</button>
        </div>
        <span class="muted" id="pdf-hint">Click or drag on page to mark up</span>
        <div style="display:flex;gap:6px">
          <button class="btn" id="pdf-zout">−</button>
          <button class="btn" id="pdf-zfit">Fit</button>
          <button class="btn" id="pdf-zin">+</button>
        </div>
      </div>
    </div>
  `;

  const thumbsEl = container.querySelector<HTMLElement>("#pdf-thumbs")!;
  const pageCanvas = container.querySelector<HTMLCanvasElement>("#pdf-page-canvas")!;
  const markCanvas = container.querySelector<HTMLCanvasElement>("#pdf-mark-canvas")!;
  const pCtx = pageCanvas.getContext("2d")!;
  const mCtx = markCanvas.getContext("2d")!;
  const pgLbl = container.querySelector<HTMLElement>("#pdf-pg-lbl")!;

  async function renderThumbnails() {
    thumbsEl.innerHTML = "";
    const count = pdfDoc.getPageCount();
    for (let i = 0; i < count; i++) {
      const card = document.createElement("div");
      card.className = `pdf-thumb-card ${i === pageIndex ? "active" : ""}`;
      const c = document.createElement("canvas");
      const pg = await pdfJsDoc.getPage(i + 1);
      const vp = pg.getViewport({ scale: 0.22 });
      c.width = vp.width;
      c.height = vp.height;
      await pg.render({ canvasContext: c.getContext("2d")!, viewport: vp }).promise;
      card.appendChild(c);
      const lbl = document.createElement("div");
      lbl.textContent = `${i + 1}`;
      lbl.style.marginTop = "4px";
      card.appendChild(lbl);
      card.onclick = () => { pageIndex = i; renderPage(); renderThumbnails(); };
      thumbsEl.appendChild(card);
    }
  }

  async function renderPage() {
    const page = await pdfJsDoc.getPage(pageIndex + 1);
    const rot = pdfDoc.getPage(pageIndex).getRotation().angle;
    const vp = page.getViewport({ scale: zoom, rotation: rot });
    pageCanvas.width = vp.width;
    pageCanvas.height = vp.height;
    markCanvas.width = vp.width;
    markCanvas.height = vp.height;
    await page.render({ canvasContext: pCtx, viewport: vp }).promise;
    pgLbl.textContent = `Page ${pageIndex + 1} of ${pdfDoc.getPageCount()}`;
    drawMarks();
  }

  function drawMarks() {
    const W = markCanvas.width;
    const H = markCanvas.height;
    mCtx.clearRect(0, 0, W, H);
    for (const m of marks.filter((x) => x.pageIndex === pageIndex)) {
      mCtx.strokeStyle = m.color;
      mCtx.fillStyle = m.color;
      mCtx.lineWidth = m.thickness;
      if (m.kind === "box") {
        mCtx.strokeRect(m.x * W, m.y * H, m.w * W, m.h * H);
      } else if (m.kind === "oval") {
        mCtx.beginPath();
        mCtx.ellipse((m.x + m.w / 2) * W, (m.y + m.h / 2) * H, Math.abs(m.w * W) / 2, Math.abs(m.h * H) / 2, 0, 0, Math.PI * 2);
        mCtx.stroke();
      } else if (m.kind === "pen" && m.points && m.points.length > 1) {
        mCtx.beginPath();
        mCtx.moveTo(m.points[0].x * W, m.points[0].y * H);
        for (const pt of m.points.slice(1)) mCtx.lineTo(pt.x * W, pt.y * H);
        mCtx.stroke();
      } else if (m.kind === "text" || m.kind === "note" || m.kind === "check" || m.kind === "date") {
        mCtx.font = `600 ${Math.round(14 * zoom)}px sans-serif`;
        if (m.kind === "note") {
          mCtx.fillStyle = "rgba(255, 232, 120, 0.85)";
          mCtx.fillRect(m.x * W - 4, m.y * H - 14 * zoom, 150, 24);
          mCtx.fillStyle = "#111";
        }
        mCtx.fillText(m.text ?? "", m.x * W, m.y * H);
      } else if (m.kind === "sign" && m.sigDataUrl) {
        const im = new Image();
        im.src = m.sigDataUrl;
        mCtx.drawImage(im, m.x * W, m.y * H, m.w * W, m.h * H);
      }
    }
  }

  function openSignatureModal(): Promise<string | null> {
    return new Promise((resolve) => {
      const overlay = document.createElement("div");
      overlay.className = "modal-backdrop";
      overlay.innerHTML = `
        <div class="modal-card" style="width:360px">
          <div style="font-weight:700;font-size:13px">Draw Signature or Import Image</div>
          <canvas id="sig-pad" width="324" height="130" style="background:#fff;border-radius:8px;cursor:crosshair"></canvas>
          <div style="display:flex;gap:8px">
            <input type="file" id="sig-import" accept="image/*" style="display:none" />
            <button class="btn" id="sig-upload">Import PNG</button>
            <button class="btn" id="sig-clear">Clear</button>
            <div class="spacer"></div>
            <button class="btn" id="sig-cancel">Cancel</button>
            <button class="btn btn-mint" id="sig-use">Use</button>
          </div>
        </div>
      `;
      document.body.appendChild(overlay);
      const pad = overlay.querySelector<HTMLCanvasElement>("#sig-pad")!;
      const pctx = pad.getContext("2d")!;
      pctx.strokeStyle = "#111";
      pctx.lineWidth = 2.5;
      pctx.lineCap = "round";
      let drawing = false;
      pad.onmousedown = (e) => { drawing = true; pctx.beginPath(); pctx.moveTo(e.offsetX, e.offsetY); };
      pad.onmousemove = (e) => { if (drawing) { pctx.lineTo(e.offsetX, e.offsetY); pctx.stroke(); } };
      pad.onmouseup = pad.onmouseleave = () => { drawing = false; };
      overlay.querySelector<HTMLButtonElement>("#sig-clear")!.onclick = () => pctx.clearRect(0, 0, pad.width, pad.height);
      overlay.querySelector<HTMLButtonElement>("#sig-upload")!.onclick = () => overlay.querySelector<HTMLInputElement>("#sig-import")!.click();
      overlay.querySelector<HTMLInputElement>("#sig-import")!.onchange = (e) => {
        const f = (e.target as HTMLInputElement).files?.[0];
        if (!f) return;
        const r = new FileReader();
        r.onload = () => { overlay.remove(); resolve(String(r.result)); };
        r.readAsDataURL(f);
      };
      overlay.querySelector<HTMLButtonElement>("#sig-cancel")!.onclick = () => { overlay.remove(); resolve(null); };
      overlay.querySelector<HTMLButtonElement>("#sig-use")!.onclick = () => {
        const url = pad.toDataURL("image/png");
        overlay.remove();
        resolve(url);
      };
    });
  }

  let dragStart: { x: number; y: number } | null = null;
  let activePen: Mark | null = null;

  markCanvas.onmousedown = (e) => {
    const x = e.offsetX / markCanvas.width;
    const y = e.offsetY / markCanvas.height;
    if (tool === "erase") {
      marks = marks.filter((m) => !(m.pageIndex === pageIndex && Math.hypot(m.x - x, m.y - y) < 0.08));
      drawMarks();
      return;
    }
    if (tool === "text" || tool === "note") {
      const txt = prompt(tool === "note" ? "Note text:" : "Text:");
      if (txt) {
        marks.push({ id: crypto.randomUUID(), pageIndex, kind: tool, x, y, w: 0.2, h: 0.05, color: inkColor, thickness, text: txt });
        drawMarks();
      }
      return;
    }
    if (tool === "check" || tool === "date") {
      const txt = tool === "check" ? "✓" : new Date().toLocaleDateString();
      marks.push({ id: crypto.randomUUID(), pageIndex, kind: tool, x, y, w: 0.12, h: 0.04, color: inkColor, thickness, text: txt });
      drawMarks();
      return;
    }
    if (tool === "sign" && signatureDataUrl) {
      marks.push({ id: crypto.randomUUID(), pageIndex, kind: "sign", x: x - 0.1, y: y - 0.04, w: 0.2, h: 0.08, color: inkColor, thickness, sigDataUrl: signatureDataUrl });
      drawMarks();
      return;
    }
    if (tool === "pen") {
      activePen = { id: crypto.randomUUID(), pageIndex, kind: "pen", x, y, w: 0, h: 0, color: inkColor, thickness, points: [{ x, y }] };
      marks.push(activePen);
      return;
    }
    if (tool === "box" || tool === "oval") {
      dragStart = { x, y };
    }
  };

  markCanvas.onmousemove = (e) => {
    const x = e.offsetX / markCanvas.width;
    const y = e.offsetY / markCanvas.height;
    if (activePen && activePen.points) {
      activePen.points.push({ x, y });
      drawMarks();
    }
  };

  markCanvas.onmouseup = (e) => {
    if (activePen) {
      activePen = null;
      return;
    }
    if (dragStart && (tool === "box" || tool === "oval")) {
      const x2 = e.offsetX / markCanvas.width;
      const y2 = e.offsetY / markCanvas.height;
      marks.push({
        id: crypto.randomUUID(),
        pageIndex,
        kind: tool,
        x: Math.min(dragStart.x, x2),
        y: Math.min(dragStart.y, y2),
        w: Math.abs(x2 - dragStart.x),
        h: Math.abs(y2 - dragStart.y),
        color: inkColor,
        thickness,
      });
      dragStart = null;
      drawMarks();
    }
  };

  container.querySelectorAll<HTMLButtonElement>("#pdf-rail button").forEach((b) => {
    b.onclick = async () => {
      const nextTool = b.dataset.tool as PdfTool;
      if (nextTool === "sign" && !signatureDataUrl) {
        const sig = await openSignatureModal();
        if (!sig) return;
        signatureDataUrl = sig;
      }
      tool = nextTool;
      container.querySelectorAll("#pdf-rail button").forEach((x) => x.classList.remove("active"));
      b.classList.add("active");
    };
  });

  container.querySelector<HTMLInputElement>("#pdf-color")!.onchange = (e) => { inkColor = (e.target as HTMLInputElement).value; };
  container.querySelector<HTMLButtonElement>("#pdf-clear-sig")!.onclick = () => { signatureDataUrl = null; };
  container.querySelector<HTMLButtonElement>("#pdf-toggle-side")!.onclick = () => {
    showPages = !showPages;
    thumbsEl.style.display = showPages ? "flex" : "none";
  };
  container.querySelector<HTMLButtonElement>("#pdf-rot-l")!.onclick = () => {
    const p = pdfDoc.getPage(pageIndex);
    p.setRotation(degrees((p.getRotation().angle + 270) % 360));
    renderPage();
  };
  container.querySelector<HTMLButtonElement>("#pdf-rot-r")!.onclick = () => {
    const p = pdfDoc.getPage(pageIndex);
    p.setRotation(degrees((p.getRotation().angle + 90) % 360));
    renderPage();
  };
  container.querySelector<HTMLButtonElement>("#pdf-del-pg")!.onclick = () => {
    if (pdfDoc.getPageCount() <= 1) return;
    pdfDoc.removePage(pageIndex);
    pageIndex = Math.min(pageIndex, pdfDoc.getPageCount() - 1);
    renderPage();
    renderThumbnails();
  };
  container.querySelector<HTMLButtonElement>("#pdf-prev")!.onclick = () => { if (pageIndex > 0) { pageIndex--; renderPage(); renderThumbnails(); } };
  container.querySelector<HTMLButtonElement>("#pdf-next")!.onclick = () => { if (pageIndex < pdfDoc.getPageCount() - 1) { pageIndex++; renderPage(); renderThumbnails(); } };
  container.querySelector<HTMLButtonElement>("#pdf-zout")!.onclick = () => { zoom = Math.max(0.5, zoom - 0.2); renderPage(); };
  container.querySelector<HTMLButtonElement>("#pdf-zfit")!.onclick = () => { zoom = 1.15; renderPage(); };
  container.querySelector<HTMLButtonElement>("#pdf-zin")!.onclick = () => { zoom = Math.min(2.6, zoom + 0.2); renderPage(); };
  container.querySelector<HTMLButtonElement>("#pdf-cancel")!.onclick = onClose;
  container.querySelector<HTMLButtonElement>("#pdf-save")!.onclick = async () => {
    const pages = pdfDoc.getPages();
    for (const m of marks) {
      const pg = pages[m.pageIndex];
      if (!pg) continue;
      const { width, height } = pg.getSize();
      const hex = m.color.replace("#", "");
      const r = parseInt(hex.slice(0, 2), 16) / 255 || 0;
      const g = parseInt(hex.slice(2, 4), 16) / 255 || 0;
      const b = parseInt(hex.slice(4, 6), 16) / 255 || 0;
      const c = rgb(r, g, b);
      if (m.kind === "text" || m.kind === "note" || m.kind === "check" || m.kind === "date") {
        pg.drawText(m.text ?? "", { x: m.x * width, y: (1 - m.y) * height, size: 14, color: c });
      } else if (m.kind === "box") {
        pg.drawRectangle({ x: m.x * width, y: (1 - m.y - m.h) * height, width: m.w * width, height: m.h * height, borderColor: c, borderWidth: m.thickness });
      } else if (m.kind === "oval") {
        pg.drawEllipse({ x: (m.x + m.w / 2) * width, y: (1 - m.y - m.h / 2) * height, xScale: (m.w * width) / 2, yScale: (m.h * height) / 2, borderColor: c, borderWidth: m.thickness });
      } else if (m.kind === "pen" && m.points && m.points.length > 1) {
        for (let i = 1; i < m.points.length; i++) {
          pg.drawLine({
            start: { x: m.points[i - 1].x * width, y: (1 - m.points[i - 1].y) * height },
            end: { x: m.points[i].x * width, y: (1 - m.points[i].y) * height },
            color: c,
            thickness: m.thickness,
          });
        }
      } else if (m.kind === "sign" && m.sigDataUrl) {
        const pngBytes = Uint8Array.from(atob(m.sigDataUrl.split(",")[1]), (ch) => ch.charCodeAt(0));
        const embedded = await pdfDoc.embedPng(pngBytes);
        pg.drawImage(embedded, { x: m.x * width, y: (1 - m.y - m.h) * height, width: m.w * width, height: m.h * height });
      }
    }
    const outBytes = await pdfDoc.save();
    let bin = "";
    for (let i = 0; i < outBytes.length; i++) bin += String.fromCharCode(outBytes[i]);
    const outPath = await invoke<string>("save_binary_output", {
      sourcePath: filePath,
      dataBase64: btoa(bin),
      toDownloads,
      suffix: "edited",
      ext: "pdf",
      targetTag: "pdf-edit",
    });
    onSaved(outPath);
  };

  await renderThumbnails();
  await renderPage();
}
