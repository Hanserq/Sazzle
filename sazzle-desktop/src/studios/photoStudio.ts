import { invoke } from "@tauri-apps/api/core";

export interface PhotoAdjust {
  brightness: number;
  contrast: number;
  saturation: number;
  warmth: number;
  exposure: number;
  highlights: number;
  shadows: number;
  vibrance: number;
  tint: number;
  sharpness: number;
  vignette: number;
}

export interface PhotoEdits {
  rotation: number;
  flipH: boolean;
  flipV: boolean;
  crop: { x: number; y: number; width: number; height: number } | null;
  scale: number;
  quality: number;
  cutout: boolean;
  adjust: PhotoAdjust;
}

const NONE_ADJUST: PhotoAdjust = {
  brightness: 0, contrast: 0, saturation: 0, warmth: 0,
  exposure: 0, highlights: 0, shadows: 0, vibrance: 0, tint: 0, sharpness: 0, vignette: 0,
};

const LOOKS: Array<{ id: string; label: string; adjust: PhotoAdjust }> = [
  { id: "original", label: "Original", adjust: { ...NONE_ADJUST } },
  { id: "vivid", label: "Vivid", adjust: { ...NONE_ADJUST, contrast: 15, saturation: 35 } },
  { id: "bright", label: "Bright", adjust: { ...NONE_ADJUST, brightness: 25, contrast: -5 } },
  { id: "warm", label: "Warm", adjust: { ...NONE_ADJUST, saturation: 10, warmth: 40 } },
  { id: "cool", label: "Cool", adjust: { ...NONE_ADJUST, saturation: 5, warmth: -40 } },
  { id: "dramatic", label: "Dramatic", adjust: { ...NONE_ADJUST, brightness: -10, contrast: 45, saturation: -20 } },
  { id: "fade", label: "Fade", adjust: { ...NONE_ADJUST, brightness: 10, contrast: -30, saturation: -25 } },
  { id: "mono", label: "Mono", adjust: { ...NONE_ADJUST, contrast: 15, saturation: -100 } },
  { id: "noir", label: "Noir", adjust: { ...NONE_ADJUST, brightness: -10, contrast: 50, saturation: -100 } },
];

export async function mountPhotoStudio(
  container: HTMLElement,
  filePath: string,
  toDownloads: boolean,
  onSaved: (outPath: string) => void,
  onClose: () => void,
) {
  const fileName = filePath.split(/[\\/]/).pop() ?? "Photo";
  let edits: PhotoEdits = {
    rotation: 0,
    flipH: false,
    flipV: false,
    crop: null,
    scale: 1,
    quality: 92,
    cutout: false,
    adjust: { ...NONE_ADJUST },
  };
  let undoStack: PhotoEdits[] = [];
  let redoStack: PhotoEdits[] = [];
  let activeTab = 0;
  let zoom = 1;
  let comparing = false;
  let saving = false;

  container.innerHTML = `
    <div class="side-panel">
      <div class="panel-header">
        <span class="panel-title">${fileName}</span>
        <span class="muted" id="ps-dims">Loading…</span>
        <div class="spacer"></div>
        <button class="btn" id="ps-zout">−</button>
        <button class="btn" id="ps-zfit">Fit</button>
        <button class="btn" id="ps-zin">+</button>
        <button class="btn" id="ps-undo" disabled>Undo</button>
        <button class="btn" id="ps-redo" disabled>Redo</button>
        <button class="btn" id="ps-compare">Compare</button>
        <select class="btn" id="ps-qual">
          <option value="100">100%</option>
          <option value="92" selected>92%</option>
          <option value="85">85%</option>
          <option value="75">75%</option>
          <option value="60">60%</option>
        </select>
        <button class="btn" id="ps-cancel">Cancel</button>
        <button class="btn btn-mint" id="ps-save">Save</button>
      </div>
      <div class="studio-canvas-area" id="ps-stage">
        <canvas id="ps-canvas" style="max-width:94%;max-height:94%;border-radius:6px;transition:transform 0.1s ease"></canvas>
      </div>
      <div class="studio-subbar" id="ps-sub"></div>
      <div class="studio-toolbar">
        <button class="pill mint active" data-tab="0">Adjust</button>
        <button class="pill mint" data-tab="1">Looks</button>
        <button class="pill mint" data-tab="2">Crop & Turn</button>
        <button class="pill mint" data-tab="3">Resize</button>
      </div>
    </div>
  `;

  const canvas = container.querySelector<HTMLCanvasElement>("#ps-canvas")!;
  const ctx = canvas.getContext("2d")!;
  const dimsEl = container.querySelector<HTMLElement>("#ps-dims")!;
  const subEl = container.querySelector<HTMLElement>("#ps-sub")!;
  const undoBtn = container.querySelector<HTMLButtonElement>("#ps-undo")!;
  const redoBtn = container.querySelector<HTMLButtonElement>("#ps-redo")!;

  const b64 = await invoke<string>("read_file_base64", { path: filePath });
  const img = new Image();
  img.src = `data:image/*;base64,${b64}`;
  await new Promise<void>((res, rej) => {
    img.onload = () => res();
    img.onerror = () => rej(new Error("Could not decode image preview"));
  });

  function cloneEdits(e: PhotoEdits): PhotoEdits {
    return JSON.parse(JSON.stringify(e));
  }

  function mutate(fn: (draft: PhotoEdits) => void) {
    undoStack.push(cloneEdits(edits));
    redoStack = [];
    const next = cloneEdits(edits);
    fn(next);
    edits = next;
    syncHistoryButtons();
    renderPreview();
  }

  function syncHistoryButtons() {
    undoBtn.disabled = undoStack.length === 0;
    redoBtn.disabled = redoStack.length === 0;
  }

  function renderPreview() {
    const rot = ((edits.rotation % 360) + 360) % 360;
    const swap = rot === 90 || rot === 270;
    const fw = swap ? img.height : img.width;
    const fh = swap ? img.width : img.height;
    const crop = edits.crop ?? { x: 0, y: 0, width: 1, height: 1 };
    const outW = Math.max(1, Math.round(fw * crop.width * edits.scale));
    const outH = Math.max(1, Math.round(fh * crop.height * edits.scale));
    dimsEl.textContent = `${outW} × ${outH}`;

    const maxPreview = 960;
    const pScale = Math.min(1, maxPreview / Math.max(fw, fh));
    const pw = Math.max(1, Math.round(fw * pScale));
    const ph = Math.max(1, Math.round(fh * pScale));

    const off = document.createElement("canvas");
    off.width = pw;
    off.height = ph;
    const octx = off.getContext("2d")!;
    octx.save();
    octx.translate(pw / 2, ph / 2);
    octx.rotate((rot * Math.PI) / 180);
    octx.scale(edits.flipH ? -1 : 1, edits.flipV ? -1 : 1);
    const dw = swap ? ph : pw;
    const dh = swap ? pw : ph;
    if (!comparing) {
      const b = 100 + edits.adjust.brightness * 0.6 + edits.adjust.exposure * 0.7;
      const c = 100 + edits.adjust.contrast * 0.8;
      const s = 100 + edits.adjust.saturation + edits.adjust.vibrance * 0.5;
      const sep = Math.max(0, edits.adjust.warmth * 0.35);
      const hue = edits.adjust.tint * 0.35;
      octx.filter = `brightness(${b}%) contrast(${c}%) saturate(${Math.max(0, s)}%) sepia(${sep}%) hue-rotate(${hue}deg)`;
    }
    octx.drawImage(img, -dw / 2, -dh / 2, dw, dh);
    octx.restore();

    const cx = Math.round(crop.x * pw);
    const cy = Math.round(crop.y * ph);
    const cw = Math.max(1, Math.round(crop.width * pw));
    const ch = Math.max(1, Math.round(crop.height * ph));
    canvas.width = cw;
    canvas.height = ch;
    ctx.drawImage(off, cx, cy, cw, ch, 0, 0, cw, ch);
    canvas.style.transform = `scale(${zoom})`;
  }

  function renderSubbar() {
    if (activeTab === 0) {
      const sliders: Array<[keyof PhotoAdjust, string]> = [
        ["brightness", "Brightness"], ["contrast", "Contrast"], ["saturation", "Saturation"],
        ["warmth", "Warmth"], ["exposure", "Exposure"], ["highlights", "Highlights"],
        ["shadows", "Shadows"], ["vibrance", "Vibrance"], ["tint", "Tint"],
        ["vignette", "Vignette"],
      ];
      subEl.innerHTML = `<div class="slider-grid">${sliders.map(([k, label]) => `
        <label class="slider-row">
          <div style="display:flex;justify-content:space-between"><span>${label}</span><span id="val-${k}">${edits.adjust[k]}</span></div>
          <input type="range" min="${k === "vignette" ? 0 : -100}" max="100" value="${edits.adjust[k]}" data-adj="${k}" />
        </label>
      `).join("")}</div>`;
      subEl.querySelectorAll<HTMLInputElement>("input[data-adj]").forEach((inp) => {
        inp.addEventListener("input", () => {
          const k = inp.dataset.adj as keyof PhotoAdjust;
          edits.adjust[k] = Number(inp.value);
          const vEl = subEl.querySelector(`#val-${k}`);
          if (vEl) vEl.textContent = inp.value;
          renderPreview();
        });
      });
    } else if (activeTab === 1) {
      subEl.innerHTML = LOOKS.map((look) => {
        const active = JSON.stringify(look.adjust) === JSON.stringify(edits.adjust);
        return `<button class="look-card ${active ? "active" : ""}" data-look="${look.id}">
          <div class="look-thumb" style="background:linear-gradient(135deg,#ec4e74,#f4d6b3);display:flex;align-items:center;justify-content:center;font-size:10px;color:#111;font-weight:700">${look.label}</div>
          <span style="font-size:11px">${look.label}</span>
        </button>`;
      }).join("");
      subEl.querySelectorAll<HTMLButtonElement>("button[data-look]").forEach((btn) => {
        btn.onclick = () => {
          const look = LOOKS.find((l) => l.id === btn.dataset.look);
          if (look) mutate((d) => { d.adjust = { ...look.adjust }; });
          renderSubbar();
        };
      });
    } else if (activeTab === 2) {
      subEl.innerHTML = `
        <button class="btn" id="cr-rotl">↺ Turn Left</button>
        <button class="btn" id="cr-rotr">↻ Turn Right</button>
        <button class="btn" id="cr-fliph">⇄ Flip H</button>
        <button class="btn" id="cr-flipv">⇅ Flip V</button>
        <button class="btn" data-aspect="1">1:1</button>
        <button class="btn" data-aspect="0.8">4:5</button>
        <button class="btn" data-aspect="1.5">3:2</button>
        <button class="btn" data-aspect="1.7777">16:9</button>
        <button class="btn btn-mint" id="cr-reset">Reset Crop</button>
      `;
      subEl.querySelector<HTMLButtonElement>("#cr-rotl")!.onclick = () => mutate((d) => { d.rotation = (d.rotation + 270) % 360; });
      subEl.querySelector<HTMLButtonElement>("#cr-rotr")!.onclick = () => mutate((d) => { d.rotation = (d.rotation + 90) % 360; });
      subEl.querySelector<HTMLButtonElement>("#cr-fliph")!.onclick = () => mutate((d) => { d.flipH = !d.flipH; });
      subEl.querySelector<HTMLButtonElement>("#cr-flipv")!.onclick = () => mutate((d) => { d.flipV = !d.flipV; });
      subEl.querySelector<HTMLButtonElement>("#cr-reset")!.onclick = () => mutate((d) => { d.crop = null; });
      subEl.querySelectorAll<HTMLButtonElement>("button[data-aspect]").forEach((btn) => {
        btn.onclick = () => {
          const target = Number(btn.dataset.aspect);
          const swap = edits.rotation === 90 || edits.rotation === 270;
          const fw = swap ? img.height : img.width;
          const fh = swap ? img.width : img.height;
          const cur = fw / fh;
          const w = cur > target ? target / cur : 1;
          const h = cur > target ? 1 : cur / target;
          mutate((d) => { d.crop = { x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h }; });
        };
      });
    } else {
      subEl.innerHTML = `
        ${[100, 75, 50, 25].map((pct) => `<button class="btn ${Math.round(edits.scale * 100) === pct ? "btn-mint" : ""}" data-pct="${pct}">${pct}%</button>`).join("")}
        ${[3840, 1920, 1280, 1080].map((px) => `<button class="btn" data-px="${px}">${px}px</button>`).join("")}
      `;
      subEl.querySelectorAll<HTMLButtonElement>("button[data-pct]").forEach((b) => {
        b.onclick = () => { mutate((d) => { d.scale = Number(b.dataset.pct) / 100; }); renderSubbar(); };
      });
      subEl.querySelectorAll<HTMLButtonElement>("button[data-px]").forEach((b) => {
        b.onclick = () => {
          const edge = Number(b.dataset.px);
          const swap = edits.rotation === 90 || edits.rotation === 270;
          const maxSide = Math.max(swap ? img.height : img.width, swap ? img.width : img.height);
          mutate((d) => { d.scale = Math.min(1, edge / maxSide); });
          renderSubbar();
        };
      });
    }
  }

  container.querySelectorAll<HTMLButtonElement>(".studio-toolbar button").forEach((b) => {
    b.onclick = () => {
      activeTab = Number(b.dataset.tab);
      container.querySelectorAll(".studio-toolbar button").forEach((x) => x.classList.remove("active"));
      b.classList.add("active");
      renderSubbar();
    };
  });

  container.querySelector<HTMLButtonElement>("#ps-zout")!.onclick = () => { zoom = Math.max(1, zoom - 0.5); renderPreview(); };
  container.querySelector<HTMLButtonElement>("#ps-zin")!.onclick = () => { zoom = Math.min(4, zoom + 0.5); renderPreview(); };
  container.querySelector<HTMLButtonElement>("#ps-zfit")!.onclick = () => { zoom = 1; renderPreview(); };
  undoBtn.onclick = () => {
    const prev = undoStack.pop();
    if (prev) { redoStack.push(cloneEdits(edits)); edits = prev; syncHistoryButtons(); renderPreview(); renderSubbar(); }
  };
  redoBtn.onclick = () => {
    const next = redoStack.pop();
    if (next) { undoStack.push(cloneEdits(edits)); edits = next; syncHistoryButtons(); renderPreview(); renderSubbar(); }
  };
  const cmpBtn = container.querySelector<HTMLButtonElement>("#ps-compare")!;
  cmpBtn.onmousedown = () => { comparing = true; renderPreview(); };
  cmpBtn.onmouseup = cmpBtn.onmouseleave = () => { comparing = false; renderPreview(); };
  container.querySelector<HTMLSelectElement>("#ps-qual")!.onchange = (e) => {
    edits.quality = Number((e.target as HTMLSelectElement).value);
  };
  container.querySelector<HTMLButtonElement>("#ps-cancel")!.onclick = onClose;
  container.querySelector<HTMLButtonElement>("#ps-save")!.onclick = async () => {
    if (saving) return;
    saving = true;
    const btn = container.querySelector<HTMLButtonElement>("#ps-save")!;
    btn.textContent = "Saving…";
    try {
      const out = await invoke<string>("apply_photo_edits", {
        payload: { path: filePath, toDownloads, ...edits },
      });
      onSaved(out);
    } catch (err) {
      btn.textContent = "Save";
      saving = false;
      alert(String(err));
    }
  };

  renderPreview();
  renderSubbar();
}
