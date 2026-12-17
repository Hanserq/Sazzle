import { invoke } from "@tauri-apps/api/core";
import * as pdfjsLib from "pdfjs-dist";
import pdfWorkerUrl from "pdfjs-dist/build/pdf.worker.min.mjs?url";
import type { SummaryResponse } from "../types";

pdfjsLib.GlobalWorkerOptions.workerSrc = pdfWorkerUrl;

async function extractPdfTextIfPossible(filePath: string): Promise<{ text?: string; pages?: number }> {
  if (!filePath.toLowerCase().endsWith(".pdf")) return {};
  try {
    const b64 = await invoke<string>("read_file_base64", { path: filePath });
    const bytes = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
    const doc = await pdfjsLib.getDocument({ data: bytes }).promise;
    const chunks: string[] = [];
    for (let i = 1; i <= Math.min(doc.numPages, 40); i++) {
      const page = await doc.getPage(i);
      const tc = await page.getTextContent();
      const str = tc.items.map((it: any) => ("str" in it ? it.str : "")).join(" ");
      if (str.trim()) chunks.push(str);
    }
    return { text: chunks.join("\n\n"), pages: doc.numPages };
  } catch {
    return {};
  }
}

export async function mountSummaryPanel(
  container: HTMLElement,
  filePath: string,
  toDownloads: boolean,
  onSaved: (outPath: string) => void,
  onClose: () => void,
) {
  const fileName = filePath.split(/[\\/]/).pop() ?? "Document";
  container.innerHTML = `
    <div class="side-panel">
      <div class="panel-header">
        <span class="panel-title">✦ AI Summary</span>
        <div class="spacer"></div>
        <button class="btn" id="sum-copy" disabled>Copy</button>
        <button class="btn btn-primary" id="sum-save" disabled>Save .md</button>
        <button class="btn" id="sum-close">Close</button>
      </div>
      <div class="panel-scroll" id="sum-body">
        <div class="muted">Reading "${fileName}"…</div>
      </div>
    </div>
  `;
  container.querySelector<HTMLButtonElement>("#sum-close")!.onclick = onClose;

  const bodyEl = container.querySelector<HTMLElement>("#sum-body")!;
  const copyBtn = container.querySelector<HTMLButtonElement>("#sum-copy")!;
  const saveBtn = container.querySelector<HTMLButtonElement>("#sum-save")!;

  try {
    const pdfData = await extractPdfTextIfPossible(filePath);
    const res = await invoke<SummaryResponse>("summarize_file", {
      path: filePath,
      clientText: pdfData.text ?? null,
      pageCount: pdfData.pages ?? null,
    });

    const s = res.summary;
    const md = [
      `# ${s.title}`,
      `> **${s.docType}** · ${res.engineUsed}`,
      "",
      `## TL;DR`,
      s.tldr,
      "",
      `## Key Points`,
      ...s.points.map((p) => `- ${p}`),
      ...(s.facts.length ? ["", `## Figures & Facts`, ...s.facts.map((f) => `- **${f.label}:** ${f.value}`)] : []),
      ...(s.actions.length ? ["", `## Actions`, ...s.actions.map((a) => `- [ ] ${a}`)] : []),
      ...(s.keywords.length ? ["", `**Keywords:** ${s.keywords.join(", ")}`] : []),
    ].join("\n");

    copyBtn.disabled = false;
    saveBtn.disabled = false;
    copyBtn.onclick = async () => {
      await navigator.clipboard.writeText(md);
      copyBtn.textContent = "Copied";
      setTimeout(() => { copyBtn.textContent = "Copy"; }, 1400);
    };
    saveBtn.onclick = async () => {
      const outPath = await invoke<string>("save_text_output", {
        sourcePath: filePath,
        text: md,
        toDownloads,
        suffix: "summary",
        ext: "md",
      });
      onSaved(outPath);
    };

    bodyEl.innerHTML = `
      <div class="v-card" style="padding:12px 14px">
        <div style="font-weight:700;font-size:13.5px">${res.name}</div>
        <div class="muted">${res.kind}${res.pages ? ` · ${res.pages} pages` : ""} · ${res.engineUsed}</div>
      </div>
      <div class="v-card" style="padding:14px">
        <div class="muted" style="font-size:10px;font-weight:700;margin-bottom:4px">${s.docType.toUpperCase()}</div>
        <div style="font-size:15px;font-weight:700;margin-bottom:8px">${s.title}</div>
        <div style="font-size:12.5px;line-height:1.5;color:#fff">${s.tldr}</div>
      </div>
      <div class="v-card" style="padding:14px">
        <div class="muted" style="font-size:10px;font-weight:700;margin-bottom:8px">KEY POINTS</div>
        <ul style="margin:0;padding-left:18px;font-size:12.5px;line-height:1.55">
          ${s.points.map((p) => `<li>${p}</li>`).join("")}
        </ul>
      </div>
      ${
        s.facts.length
          ? `<div class="v-card" style="padding:14px">
              <div class="muted" style="font-size:10px;font-weight:700;margin-bottom:8px">FIGURES & FACTS</div>
              <div style="display:flex;gap:8px;flex-wrap:wrap">
                ${s.facts.map((f) => `<div style="padding:6px 10px;border-radius:8px;background:rgba(255,255,255,0.06);font-size:11.5px"><b>${f.label}:</b> ${f.value}</div>`).join("")}
              </div>
            </div>`
          : ""
      }
      <div class="v-card" style="padding:14px">
        <div class="muted" style="font-size:10px;font-weight:700;margin-bottom:8px">ASK DOCUMENT</div>
        <div style="display:flex;gap:8px">
          <input id="qa-input" class="input-field" placeholder="Ask a question about this file…" />
          <button class="btn btn-primary" id="qa-ask">Ask</button>
        </div>
        <div id="qa-list" style="margin-top:10px;display:flex;flex-direction:column;gap:8px"></div>
      </div>
    `;

    const qaInput = bodyEl.querySelector<HTMLInputElement>("#qa-input")!;
    const qaList = bodyEl.querySelector<HTMLElement>("#qa-list")!;
    async function ask() {
      const q = qaInput.value.trim();
      if (!q) return;
      qaInput.value = "";
      const row = document.createElement("div");
      row.style.cssText = "padding:8px 10px;border-radius:8px;background:rgba(255,255,255,0.05);font-size:12px";
      row.innerHTML = `<div style="font-weight:700;margin-bottom:3px">${q}</div><div class="muted">Thinking…</div>`;
      qaList.prepend(row);
      const ans = await invoke<string>("ask_summary_question", { rawText: res.rawText, question: q });
      row.querySelector(".muted")!.textContent = ans;
    }
    bodyEl.querySelector<HTMLButtonElement>("#qa-ask")!.onclick = ask;
    qaInput.onkeydown = (e) => { if (e.key === "Enter") ask(); };
  } catch (err) {
    bodyEl.innerHTML = `<div style="color:#f87171;font-size:13px">${String(err)}</div>`;
  }
}
