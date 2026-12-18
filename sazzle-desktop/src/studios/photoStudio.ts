import { invoke } from "@tauri-apps/api/core";
import { listen, type UnlistenFn } from "@tauri-apps/api/event";
import type {
  HealSpot,
  PhotoAdjust,
  PhotoCrop,
  PhotoEditsPayload,
  SelectivePoint,
} from "../types";

type PhotoEdits = Omit<PhotoEditsPayload, "path" | "toDownloads">;
type InspectorModule = "light" | "color" | "effects" | "local" | "presets" | "crop";
type ColorChannelIdx = 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7;

interface CustomPreset {
  id: string;
  label: string;
  adjust: PhotoAdjust;
}

const CLIPBOARD_KEY = "sazzle.photo.clipboard.v1";
const PRESETS_KEY = "sazzle.photo.presets.v1";

const HSL_COLORS: Array<{ name: string; color: string }> = [
  { name: "Red", color: "#EF4444" },
  { name: "Org", color: "#F97316" },
  { name: "Yel", color: "#EAB308" },
  { name: "Grn", color: "#22C55E" },
  { name: "Aqu", color: "#06B6D4" },
  { name: "Blu", color: "#3B82F6" },
  { name: "Prp", color: "#A855F7" },
  { name: "Mag", color: "#EC4899" },
];
const HSL_CENTERS = [0, 30, 60, 120, 175, 230, 275, 320];

function defaultAdjust(): PhotoAdjust {
  return {
    brightness: 0,
    contrast: 0,
    saturation: 0,
    warmth: 0,
    exposure: 0,
    highlights: 0,
    shadows: 0,
    whites: 0,
    blacks: 0,
    vibrance: 0,
    tint: 0,
    texture: 0,
    clarity: 0,
    ambiance: 0,
    dehaze: 0,
    fade: 0,
    sharpness: 0,
    noiseReduction: 0,
    vignette: 0,
    vignetteMidpoint: 50,
    grain: 0,
    shadowHue: 0,
    shadowSat: 0,
    highlightHue: 0,
    highlightSat: 0,
    colorBalance: 0,
    curve: { blacks: 0, shadows: 0, midtones: 0, highlights: 0, whites: 0 },
    hsl: { hue: [0, 0, 0, 0, 0, 0, 0, 0], saturation: [0, 0, 0, 0, 0, 0, 0, 0], luminance: [0, 0, 0, 0, 0, 0, 0, 0] },
  };
}

function makeLook(label: string, patch: Partial<PhotoAdjust>): { id: string; label: string; adjust: PhotoAdjust } {
  const base = defaultAdjust();
  return {
    id: label.toLowerCase().replace(/[^a-z0-9]+/g, "-"),
    label,
    adjust: {
      ...base,
      ...patch,
      curve: { ...base.curve, ...(patch.curve ?? {}) },
      hsl: {
        hue: [...(patch.hsl?.hue ?? base.hsl.hue)],
        saturation: [...(patch.hsl?.saturation ?? base.hsl.saturation)],
        luminance: [...(patch.hsl?.luminance ?? base.hsl.luminance)],
      },
    },
  };
}

const BUILTIN_LOOKS = [
  makeLook("Original", {}),
  makeLook("Portra Warm", { exposure: 8, contrast: -6, shadows: 22, warmth: 18, vibrance: 16, fade: 14, grain: 10, highlightHue: 40, highlightSat: 12 }),
  makeLook("Cinestill", { contrast: 18, highlights: -24, shadows: 20, warmth: -18, saturation: 12, shadowHue: 205, shadowSat: 26, highlightHue: 18, highlightSat: 20, grain: 14 }),
  makeLook("Velvia Vivid", { contrast: 20, saturation: 28, vibrance: 32, clarity: 18, blacks: -14 }),
  makeLook("Golden Hour", { exposure: 6, highlights: -16, shadows: 24, warmth: 36, vibrance: 22, ambiance: 16, highlightHue: 38, highlightSat: 25 }),
  makeLook("Teal & Orange", { contrast: 18, vibrance: 18, shadowHue: 195, shadowSat: 34, highlightHue: 30, highlightSat: 28 }),
  makeLook("Moody Matte", { exposure: -8, contrast: 16, blacks: -12, fade: 34, saturation: -18, vignette: 28 }),
  makeLook("Airy Pastel", { exposure: 16, highlights: -20, shadows: 34, contrast: -14, saturation: -12, fade: 18 }),
  makeLook("Crisp Editorial", { contrast: 16, clarity: 28, texture: 22, sharpness: 24, vibrance: 10 }),
  makeLook("Snapseed Pop", { ambiance: 36, structure: undefined } as any),
  makeLook("Classic B&W", { contrast: 22, saturation: -100, clarity: 20, grain: 12 }),
  makeLook("High Noir", { contrast: 46, blacks: -28, highlights: -15, saturation: -100, vignette: 42, grain: 18 }),
  makeLook("Sepia Film", { contrast: 14, saturation: -85, warmth: 42, fade: 22, shadowHue: 35, shadowSat: 38, grain: 16 }),
  makeLook("Dramatic HDR", { highlights: -42, shadows: 46, ambiance: 38, clarity: 42, saturation: 18 }),
  makeLook("Clean Studio", { exposure: 10, whites: 16, highlights: -12, shadows: 18, noiseReduction: 20, sharpness: 18 }),
];
// Fix Snapseed Pop properties explicitly
BUILTIN_LOOKS[9] = makeLook("Snapseed Pop", { ambiance: 38, clarity: 28, texture: 22, saturation: 18, contrast: 14 });

function cloneEdits(e: PhotoEdits): PhotoEdits {
  return JSON.parse(JSON.stringify(e)) as PhotoEdits;
}

function defaultEdits(): PhotoEdits {
  return {
    rotation: 0,
    flipH: false,
    flipV: false,
    crop: null,
    straighten: 0,
    perspectiveV: 0,
    perspectiveH: 0,
    scale: 1,
    quality: 92,
    cutout: false,
    format: null,
    adjust: defaultAdjust(),
    selectivePoints: [],
    healSpots: [],
  };
}

function loadCustomPresets(): CustomPreset[] {
  try {
    const raw = localStorage.getItem(PRESETS_KEY);
    return raw ? (JSON.parse(raw) as CustomPreset[]) : [];
  } catch {
    return [];
  }
}

function saveCustomPresets(list: CustomPreset[]) {
  try {
    localStorage.setItem(PRESETS_KEY, JSON.stringify(list.slice(0, 24)));
  } catch {
    // ignore storage quota errors
  }
}

function mimeForPath(path: string): string {
  const ext = path.split(".").pop()?.toLowerCase() ?? "png";
  if (ext === "jpg" || ext === "jpeg") return "image/jpeg";
  if (ext === "webp") return "image/webp";
  if (ext === "gif") return "image/gif";
  if (ext === "bmp") return "image/bmp";
  if (ext === "svg") return "image/svg+xml";
  return "image/png";
}

function hslToRgb(hDeg: number, s: number, l: number): [number, number, number] {
  if (s < 1e-4) return [l, l, l];
  const h = (((hDeg % 360) + 360) % 360) / 360;
  const q = l < 0.5 ? l * (1 + s) : l + s - l * s;
  const p = 2 * l - q;
  const h2c = (t: number) => {
    let tt = t;
    if (tt < 0) tt += 1;
    if (tt > 1) tt -= 1;
    if (tt < 1 / 6) return p + (q - p) * 6 * tt;
    if (tt < 0.5) return q;
    if (tt < 2 / 3) return p + (q - p) * (2 / 3 - tt) * 6;
    return p;
  };
  return [h2c(h + 1 / 3), h2c(h), h2c(h - 1 / 3)];
}

function rgbToHsl(r: number, g: number, b: number): [number, number, number] {
  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  const l = (max + min) * 0.5;
  const d = max - min;
  if (d < 1e-4) return [0, 0, l];
  const s = l > 0.5 ? d / Math.max(1e-4, 2 - max - min) : d / Math.max(1e-4, max + min);
  let h = 0;
  if (max === r) h = (g - b) / d + (g < b ? 6 : 0);
  else if (max === g) h = (b - r) / d + 2;
  else h = (r - g) / d + 4;
  return [(h / 6) * 360, s, l];
}

function buildCurveLut(c: PhotoAdjust["curve"]): Float32Array {
  const pts = [
    Math.min(0.45, Math.max(0, c.blacks / 100 * 0.25)),
    Math.min(0.7, Math.max(0.02, 0.25 + (c.shadows / 100) * 0.22)),
    Math.min(0.92, Math.max(0.08, 0.5 + (c.midtones / 100) * 0.25)),
    Math.min(0.98, Math.max(0.3, 0.75 + (c.highlights / 100) * 0.22)),
    Math.min(1, Math.max(0.55, 1 + (c.whites / 100) * 0.25)),
  ];
  const lut = new Float32Array(256);
  for (let i = 0; i < 256; i++) {
    const t = (i / 255) * 4;
    const seg = Math.min(3, Math.floor(t));
    const u = t - seg;
    const p0 = seg === 0 ? pts[0] : pts[seg - 1];
    const p1 = pts[seg];
    const p2 = pts[seg + 1];
    const p3 = seg + 2 >= pts.length ? pts[4] : pts[seg + 2];
    const u2 = u * u;
    const u3 = u2 * u;
    const val = 0.5 * ((2 * p1) + (-p0 + p2) * u + (2 * p0 - 5 * p1 + 4 * p2 - p3) * u2 + (-p0 + 3 * p1 - 3 * p2 + p3) * u3);
    lut[i] = Math.min(1, Math.max(0, val));
  }
  return lut;
}

export async function mountPhotoStudio(
  container: HTMLElement,
  filePath: string,
  toDownloads: boolean,
  onSaved: (outPath: string) => void,
  onClose: () => void,
) {
  const fileName = filePath.split(/[\\/]/).pop() ?? "Photo";
  let edits: PhotoEdits = defaultEdits();
  let undoStack: PhotoEdits[] = [];
  let redoStack: PhotoEdits[] = [];
  let activeModule: InspectorModule = "light";
  let activeColorIdx: ColorChannelIdx = 0;
  let activeSelIdx = -1;
  let toolMode: "view" | "crop" | "selective" | "heal" = "view";
  let healBrushSize = 0.05;
  let healSourceNorm: { x: number; y: number } | null = null;
  let zoom = 1;
  let splitCompare = false;
  let splitFrac = 0.5;
  let showClipAlerts = false;
  let comparing = false;
  let saving = false;
  let cropAspect: number | null = null;
  let customPresets = loadCustomPresets();
  let destroyed = false;

  container.innerHTML = `
    <div class="ph-studio">
      <div class="pc-topbar" id="ph-topbar" data-tauri-drag-region>
        <div class="pc-traffic">
          <button class="tl-btn tl-close" id="ph-tl-close" title="Close Studio"><span>×</span></button>
          <button class="tl-btn tl-min" id="ph-tl-min" title="Minimize"><span>−</span></button>
          <button class="tl-btn tl-full" id="ph-tl-full" title="Fullscreen (⌃⌘F)"><span>+</span></button>
        </div>
        <span class="pc-file-title">${fileName}</span>
        <span class="muted" id="ph-dims" style="font-size:11px">Loading…</span>
        <div class="pc-top-actions" style="margin-left:auto">
          <button class="pc-icon-btn" id="ph-undo" disabled title="Undo (Ctrl+Z)">↶</button>
          <button class="pc-icon-btn" id="ph-redo" disabled title="Redo (Ctrl+Shift+Z)">↷</button>
          <button class="pc-btn pc-btn-subtle" id="ph-auto" title="Auto Tone">✨ Auto</button>
          <button class="pc-btn pc-btn-subtle" id="ph-copy" title="Copy Adjustments">Copy</button>
          <button class="pc-btn pc-btn-subtle" id="ph-paste" title="Paste Adjustments">Paste</button>
          <button class="pc-btn pc-btn-subtle" id="ph-split" title="Toggle Split Before/After">◫ Split</button>
          <button class="pc-btn pc-btn-subtle" id="ph-compare" title="Hold for Original (Space)">👁</button>
          <button class="pc-btn pc-btn-subtle" id="ph-reset">Reset</button>
          <select class="pc-select" id="ph-fmt" title="Output Format">
            <option value="">Original</option>
            <option value="jpg">JPG</option>
            <option value="png">PNG</option>
            <option value="webp">WebP</option>
          </select>
          <select class="pc-select" id="ph-qual" title="Export Quality">
            <option value="100">100%</option>
            <option value="95">95%</option>
            <option value="92" selected>92%</option>
            <option value="85">85%</option>
            <option value="75">75%</option>
            <option value="60">60%</option>
          </select>
          <button class="pc-btn pc-btn-primary" id="ph-save">Export</button>
        </div>
      </div>

      <div class="ph-body">
        <div class="ph-canvas-stage" id="ph-stage">
          <div class="ph-frame" id="ph-frame">
            <canvas id="ph-canvas"></canvas>
            <div class="ph-overlay-layer" id="ph-overlay"></div>
          </div>
          <div class="pc-page-pill" style="bottom:14px">
            <button class="pc-pill-btn" id="ph-zout">−</button>
            <button class="pc-pill-btn" id="ph-zfit">Fit</button>
            <button class="pc-pill-btn" id="ph-zin">+</button>
            <div class="pc-pill-sep"></div>
            <span id="ph-mode-hint" style="font-size:11px;padding:0 6px;color:#9CA3AF">Pinch to zoom</span>
          </div>
        </div>

        <aside class="ph-inspector">
          <div class="ph-hist-box">
            <canvas id="ph-hist" width="260" height="58"></canvas>
            <div class="ph-hist-bar">
              <span>Histogram</span>
              <button class="pc-subbtn" id="ph-clip-btn" title="Toggle Shadow/Highlight Clipping Warning">△ Clip</button>
            </div>
          </div>
          <div class="ph-mod-tabs" id="ph-mod-tabs">
            <button class="ph-mtab is-active" data-mod="light">Light</button>
            <button class="ph-mtab" data-mod="color">Color</button>
            <button class="ph-mtab" data-mod="effects">Effects</button>
            <button class="ph-mtab" data-mod="local">Local</button>
            <button class="ph-mtab" data-mod="presets">Presets</button>
            <button class="ph-mtab" data-mod="crop">Crop</button>
          </div>
          <div class="ph-panel-body" id="ph-panel-body"></div>
        </aside>
      </div>
    </div>
  `;

  const stageEl = container.querySelector<HTMLElement>("#ph-stage")!;
  const frameEl = container.querySelector<HTMLElement>("#ph-frame")!;
  const canvas = container.querySelector<HTMLCanvasElement>("#ph-canvas")!;
  const ctx = canvas.getContext("2d", { willReadFrequently: true })!;
  const overlayEl = container.querySelector<HTMLElement>("#ph-overlay")!;
  const histCanvas = container.querySelector<HTMLCanvasElement>("#ph-hist")!;
  const hctx = histCanvas.getContext("2d")!;
  const dimsEl = container.querySelector<HTMLElement>("#ph-dims")!;
  const panelBody = container.querySelector<HTMLElement>("#ph-panel-body")!;
  const undoBtn = container.querySelector<HTMLButtonElement>("#ph-undo")!;
  const redoBtn = container.querySelector<HTMLButtonElement>("#ph-redo")!;

  const b64 = await invoke<string>("read_file_base64", { path: filePath });
  const img = new Image();
  img.src = `data:${mimeForPath(filePath)};base64,${b64}`;
  await new Promise<void>((res, rej) => {
    img.onload = () => res();
    img.onerror = () => rej(new Error("Could not decode image preview in WebView"));
  });

  // Downsampled working proxy for instant 60fps previews; full res renders in Rust on Export
  const srcProxy = document.createElement("canvas");
  const maxProxy = 1100;
  const pScale = Math.min(1, maxProxy / Math.max(img.width, img.height));
  srcProxy.width = Math.max(1, Math.round(img.width * pScale));
  srcProxy.height = Math.max(1, Math.round(img.height * pScale));
  srcProxy.getContext("2d")!.drawImage(img, 0, 0, srcProxy.width, srcProxy.height);

  function syncHistoryButtons() {
    undoBtn.disabled = undoStack.length === 0;
    redoBtn.disabled = redoStack.length === 0;
  }

  function pushUndo() {
    undoStack.push(cloneEdits(edits));
    if (undoStack.length > 40) undoStack.shift();
    redoStack = [];
    syncHistoryButtons();
  }

  function mutate(fn: (d: PhotoEdits) => void) {
    pushUndo();
    const next = cloneEdits(edits);
    fn(next);
    edits = next;
    renderPreview();
    renderInspector();
  }

  function previewSlider(fn: (d: PhotoEdits) => void) {
    fn(edits);
    renderPreview();
  }

  function buildOrientedCanvas(): HTMLCanvasElement {
    const swap = edits.rotation === 90 || edits.rotation === 270;
    const baseW = swap ? srcProxy.height : srcProxy.width;
    const baseH = swap ? srcProxy.width : srcProxy.height;

    const orient = document.createElement("canvas");
    orient.width = baseW;
    orient.height = baseH;
    const octx = orient.getContext("2d")!;
    octx.save();
    octx.translate(baseW / 2, baseH / 2);
    octx.rotate((edits.rotation * Math.PI) / 180);
    octx.scale(edits.flipH ? -1 : 1, edits.flipV ? -1 : 1);
    if (Math.abs(edits.straighten) >= 0.05 && !comparing) {
      const rad = (edits.straighten * Math.PI) / 180;
      const asp = baseW / Math.max(1, baseH);
      const z = Math.max(1, Math.abs(Math.cos(rad)) + Math.abs(Math.sin(rad)) * Math.max(asp, 1 / asp));
      octx.scale(z, z);
      octx.rotate(rad);
    }
    octx.drawImage(srcProxy, -srcProxy.width / 2, -srcProxy.height / 2);
    octx.restore();

    if (!edits.crop || toolMode === "crop") {
      return orient;
    }
    const c = edits.crop;
    const sx = Math.round(c.x * orient.width);
    const sy = Math.round(c.y * orient.height);
    const sw = Math.max(8, Math.round(c.width * orient.width));
    const sh = Math.max(8, Math.round(c.height * orient.height));
    const cropped = document.createElement("canvas");
    cropped.width = sw;
    cropped.height = sh;
    cropped.getContext("2d")!.drawImage(orient, sx, sy, sw, sh, 0, 0, sw, sh);
    return cropped;
  }

  function applyPixelPipeline(imgData: ImageData) {
    const data = imgData.data;
    const w = imgData.width;
    const h = imgData.height;
    const a = edits.adjust;

    // Heal spots preview pass
    if (edits.healSpots.length) {
      const snap = new Uint8ClampedArray(data);
      const minD = Math.min(w, h);
      for (const sp of edits.healSpots) {
        const tx = sp.x * w;
        const ty = sp.y * h;
        const sbx = sp.sourceX * w;
        const sby = sp.sourceY * h;
        const rpx = Math.max(3, sp.radius * minD);
        const x0 = Math.max(0, Math.floor(tx - rpx));
        const x1 = Math.min(w - 1, Math.ceil(tx + rpx));
        const y0 = Math.max(0, Math.floor(ty - rpx));
        const y1 = Math.min(h - 1, Math.ceil(ty + rpx));
        for (let y = y0; y <= y1; y++) {
          for (let x = x0; x <= x1; x++) {
            const dx = x - tx;
            const dy = y - ty;
            const d = Math.hypot(dx, dy);
            if (d > rpx) continue;
            const t = 1 - d / rpx;
            const weight = t * t * (3 - 2 * t);
            const sx = Math.min(w - 1, Math.max(0, Math.round(sbx + dx)));
            const sy = Math.min(h - 1, Math.max(0, Math.round(sby + dy)));
            const si = (sy * w + sx) * 4;
            const di = (y * w + x) * 4;
            data[di] = Math.round(data[di] * (1 - weight) + snap[si] * weight);
            data[di + 1] = Math.round(data[di + 1] * (1 - weight) + snap[si + 1] * weight);
            data[di + 2] = Math.round(data[di + 2] * (1 - weight) + snap[si + 2] * weight);
          }
        }
      }
    }

    // Selective reference samples
    const selRefs = edits.selectivePoints.map((pt) => {
      const px = Math.min(w - 1, Math.max(0, Math.round(pt.x * w)));
      const py = Math.min(h - 1, Math.max(0, Math.round(pt.y * h)));
      const idx = (py * w + px) * 4;
      return [data[idx] / 255, data[idx + 1] / 255, data[idx + 2] / 255];
    });

    const expMult = Math.pow(2, (a.exposure / 100) * 1.35);
    const bright = (a.brightness / 100) * 0.36;
    const contrast = 1 + (a.contrast / 100) * 0.72 + (a.clarity / 100) * 0.16;
    const dehaze = a.dehaze / 100;
    const fade = Math.min(1, Math.max(0, a.fade / 100)) * 0.22;
    const satBase = 1 + a.saturation / 100;
    const vib = a.vibrance / 100;
    const warmth = (a.warmth / 100) * 0.14;
    const tint = (a.tint / 100) * 0.1;
    const ambiance = a.ambiance / 100;
    const whitesAdj = (a.whites / 100) * 0.25;
    const blacksAdj = (a.blacks / 100) * 0.25;
    const shSat = (a.shadowSat / 100) * 0.35;
    const hiSat = (a.highlightSat / 100) * 0.35;
    const splitBal = 0.5 + (a.colorBalance / 100) * 0.35;
    const shRgb = shSat > 0.005 ? hslToRgb(a.shadowHue, 0.85, 0.5) : [0, 0, 0];
    const hiRgb = hiSat > 0.005 ? hslToRgb(a.highlightHue, 0.85, 0.5) : [0, 0, 0];
    const vig = Math.max(-1, Math.min(1, a.vignette / 100));
    const vigMid = Math.max(0.05, Math.min(0.95, a.vignetteMidpoint / 100));
    const grain = Math.max(0, Math.min(1, a.grain / 100)) * 0.12;
    const curveLut = buildCurveLut(a.curve);
    const curveActive =
      Math.abs(a.curve.blacks) > 0.1 ||
      Math.abs(a.curve.shadows) > 0.1 ||
      Math.abs(a.curve.midtones) > 0.1 ||
      Math.abs(a.curve.highlights) > 0.1 ||
      Math.abs(a.curve.whites) > 0.1;
    const hslActive =
      a.hsl.hue.some((v) => Math.abs(v) > 0.2) ||
      a.hsl.saturation.some((v) => Math.abs(v) > 0.2) ||
      a.hsl.luminance.some((v) => Math.abs(v) > 0.2);

    const histR = new Uint32Array(64);
    const histG = new Uint32Array(64);
    const histB = new Uint32Array(64);

    for (let y = 0; y < h; y++) {
      const ny = (y / Math.max(1, h) - 0.5) * 2;
      const fyNorm = y / Math.max(1, h);
      for (let x = 0; x < w; x++) {
        const i = (y * w + x) * 4;
        if (splitCompare && x / Math.max(1, w) < splitFrac) {
          histR[data[i] >> 2]++;
          histG[data[i + 1] >> 2]++;
          histB[data[i + 2] >> 2]++;
          continue;
        }

        let r = data[i] / 255;
        let g = data[i + 1] / 255;
        let b = data[i + 2] / 255;

        r *= expMult;
        g *= expMult;
        b *= expMult;
        r = (r + bright - 0.5) * contrast + 0.5;
        g = (g + bright - 0.5) * contrast + 0.5;
        b = (b + bright - 0.5) * contrast + 0.5;

        if (Math.abs(dehaze) > 0.005) {
          const dDen = Math.max(0.4, 1 - 0.16 * dehaze);
          r = (r - 0.1 * dehaze) / dDen;
          g = (g - 0.1 * dehaze) / dDen;
          b = (b - 0.1 * dehaze) / dDen;
        }

        const lum = Math.min(1.2, Math.max(0, 0.2126 * r + 0.7152 * g + 0.0722 * b));
        if (Math.abs(ambiance) > 0.005) {
          const da = (0.5 - lum) * ambiance * 0.2;
          r += da;
          g += da;
          b += da;
        }
        if (Math.abs(a.highlights) > 0.5 && lum > 0.45) {
          const d = (a.highlights / 100) * ((lum - 0.45) / 0.55) * 0.42;
          r += d; g += d; b += d;
        }
        if (Math.abs(a.shadows) > 0.5 && lum < 0.55) {
          const d = (a.shadows / 100) * ((0.55 - lum) / 0.55) * 0.42;
          r += d; g += d; b += d;
        }
        if (Math.abs(whitesAdj) > 0.002 && lum > 0.65) {
          const d = whitesAdj * ((lum - 0.65) / 0.35);
          r += d; g += d; b += d;
        }
        if (Math.abs(blacksAdj) > 0.002 && lum < 0.35) {
          const d = blacksAdj * ((0.35 - lum) / 0.35);
          r += d; g += d; b += d;
        }
        if (fade > 0.002) {
          r = fade + r * (1 - fade * 0.45);
          g = fade + g * (1 - fade * 0.45);
          b = fade + b * (1 - fade * 0.45);
        }
        if (curveActive) {
          const li = (v: number) => curveLut[Math.min(255, Math.max(0, Math.round(v * 255)))];
          r = li(r); g = li(g); b = li(b);
        }

        r += warmth;
        b -= warmth;
        g += tint;

        const lum2 = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        const curSat = Math.min(1, Math.max(0, Math.max(r, g, b) - Math.min(r, g, b)));
        const dynSat = satBase + vib * (1 - curSat) * 0.85 + ambiance * 0.18 + dehaze * 0.22;
        r = lum2 + (r - lum2) * dynSat;
        g = lum2 + (g - lum2) * dynSat;
        b = lum2 + (b - lum2) * dynSat;

        if (hslActive) {
          const [hDeg, sVal, lVal] = rgbToHsl(
            Math.min(1, Math.max(0, r)),
            Math.min(1, Math.max(0, g)),
            Math.min(1, Math.max(0, b)),
          );
          if (sVal > 0.02) {
            let dh = 0; let ds = 0; let dl = 0;
            for (let k = 0; k < 8; k++) {
              let diff = Math.abs(hDeg - HSL_CENTERS[k]);
              if (diff > 180) diff = 360 - diff;
              if (diff < 42) {
                const wk = 1 - diff / 42;
                dh += a.hsl.hue[k] * 0.45 * wk;
                ds += (a.hsl.saturation[k] / 100) * wk;
                dl += (a.hsl.luminance[k] / 100) * 0.35 * wk;
              }
            }
            const [nr, ng, nb] = hslToRgb(hDeg + dh, Math.min(1, Math.max(0, sVal * (1 + ds))), Math.min(1, Math.max(0, lVal + dl * (1 - Math.abs(lVal - 0.5)))));
            r = nr; g = ng; b = nb;
          }
        }

        if (shSat > 0.005 || hiSat > 0.005) {
          const lt = Math.min(1, Math.max(0, 0.2126 * r + 0.7152 * g + 0.0722 * b));
          if (lt < splitBal && shSat > 0.005) {
            const sw = ((splitBal - lt) / Math.max(0.1, splitBal)) * shSat;
            r = r * (1 - sw) + shRgb[0] * sw;
            g = g * (1 - sw) + shRgb[1] * sw;
            b = b * (1 - sw) + shRgb[2] * sw;
          } else if (lt >= splitBal && hiSat > 0.005) {
            const hw = ((lt - splitBal) / Math.max(0.1, 1 - splitBal)) * hiSat;
            r = r * (1 - hw) + hiRgb[0] * hw;
            g = g * (1 - hw) + hiRgb[1] * hw;
            b = b * (1 - hw) + hiRgb[2] * hw;
          }
        }

        if (edits.selectivePoints.length) {
          const fxNorm = x / Math.max(1, w);
          for (let sIdx = 0; sIdx < edits.selectivePoints.length; sIdx++) {
            const pt = edits.selectivePoints[sIdx];
            const ref = selRefs[sIdx];
            const dist = Math.hypot(fxNorm - pt.x, fyNorm - pt.y);
            const rad = Math.max(0.04, pt.radius);
            if (dist < rad) {
              const dw = 1 - dist / rad;
              const cd = Math.hypot(r - ref[0], g - ref[1], b - ref[2]);
              const cw = Math.max(0.2, Math.min(1, 1 - cd * 1.4));
              const ws = dw * dw * cw;
              const sb = (pt.brightness / 100) * 0.45 * ws;
              const sc = 1 + (pt.contrast / 100) * 0.7 * ws;
              const ss = 1 + (pt.saturation / 100) * ws;
              r = (r - 0.5) * sc + 0.5 + sb;
              g = (g - 0.5) * sc + 0.5 + sb;
              b = (b - 0.5) * sc + 0.5 + sb;
              const ls = 0.2126 * r + 0.7152 * g + 0.0722 * b;
              r = ls + (r - ls) * ss;
              g = ls + (g - ls) * ss;
              b = ls + (b - ls) * ss;
            }
          }
        }

        if (Math.abs(vig) > 0.005) {
          const nx = (x / Math.max(1, w) - 0.5) * 2;
          const dist = Math.hypot(nx, ny);
          const over = Math.max(0, Math.min(1, (dist - vigMid) / Math.max(0.1, 1.42 - vigMid)));
          const amt = over * over * vig;
          if (vig > 0) {
            const fv = Math.max(0.1, 1 - amt * 0.85);
            r *= fv; g *= fv; b *= fv;
          } else {
            const lift = -amt * 0.45;
            r += lift; g += lift; b += lift;
          }
        }

        if (grain > 0.002) {
          const lg = Math.min(1, Math.max(0, 0.2126 * r + 0.7152 * g + 0.0722 * b));
          const rnd = (((Math.sin(x * 12.9898 + y * 78.233) * 43758.5453) % 1) + 1) % 1;
          const ga = (rnd * 2 - 1) * grain * (0.35 + 2.4 * lg * (1 - lg));
          r += ga; g += ga; b += ga;
        }

        const rc = Math.min(255, Math.max(0, Math.round(r * 255)));
        const gc = Math.min(255, Math.max(0, Math.round(g * 255)));
        const bc = Math.min(255, Math.max(0, Math.round(b * 255)));

        if (showClipAlerts && (rc >= 253 && gc >= 253 && bc >= 253)) {
          data[i] = 242; data[i + 1] = 58; data[i + 2] = 98;
        } else if (showClipAlerts && (rc <= 2 && gc <= 2 && bc <= 2)) {
          data[i] = 45; data[i + 1] = 129; data[i + 2] = 255;
        } else {
          data[i] = rc; data[i + 1] = gc; data[i + 2] = bc;
        }

        histR[rc >> 2]++;
        histG[gc >> 2]++;
        histB[bc >> 2]++;
      }
    }

    drawHistogram(histR, histG, histB);
  }

  function drawHistogram(hr: Uint32Array, hg: Uint32Array, hb: Uint32Array) {
    const W = histCanvas.width;
    const H = histCanvas.height;
    hctx.clearRect(0, 0, W, H);
    hctx.fillStyle = "rgba(0,0,0,0.28)";
    hctx.fillRect(0, 0, W, H);

    let peak = 1;
    for (let i = 2; i < 62; i++) {
      peak = Math.max(peak, hr[i], hg[i], hb[i]);
    }
    const plot = (bins: Uint32Array, color: string) => {
      hctx.beginPath();
      hctx.moveTo(0, H);
      for (let i = 0; i < 64; i++) {
        const x = (i / 63) * W;
        const y = H - Math.min(1, bins[i] / peak) * (H - 6);
        hctx.lineTo(x, y);
      }
      hctx.lineTo(W, H);
      hctx.closePath();
      hctx.fillStyle = color;
      hctx.fill();
    };
    hctx.globalCompositeOperation = "screen";
    plot(hr, "rgba(239,68,68,0.52)");
    plot(hg, "rgba(34,197,94,0.52)");
    plot(hb, "rgba(59,130,246,0.56)");
    hctx.globalCompositeOperation = "source-over";
  }

  function renderPreview() {
    const oriented = buildOrientedCanvas();
    const outW = oriented.width;
    const outH = oriented.height;
    canvas.width = outW;
    canvas.height = outH;

    const fullSwap = edits.rotation === 90 || edits.rotation === 270;
    const realW = Math.round((fullSwap ? img.height : img.width) * (edits.crop ? edits.crop.width : 1) * edits.scale);
    const realH = Math.round((fullSwap ? img.width : img.height) * (edits.crop ? edits.crop.height : 1) * edits.scale);
    dimsEl.textContent = `${realW} × ${realH}`;

    ctx.drawImage(oriented, 0, 0);
    if (!comparing) {
      const id = ctx.getImageData(0, 0, outW, outH);
      applyPixelPipeline(id);
      ctx.putImageData(id, 0, 0);
    }

    frameEl.style.transform = `scale(${zoom})`;
    renderCanvasOverlay();
  }

  function renderCanvasOverlay() {
    const parts: string[] = [];
    if (splitCompare && !comparing) {
      parts.push(`<div class="ph-split-line" style="left:${splitFrac * 100}%"><div class="ph-split-knob">⇄</div></div>`);
    }
    if (toolMode === "crop") {
      const c = edits.crop ?? { x: 0.08, y: 0.08, width: 0.84, height: 0.84 };
      parts.push(`
        <div class="ph-crop-rect" style="left:${c.x * 100}%;top:${c.y * 100}%;width:${c.width * 100}%;height:${c.height * 100}%">
          <div class="ph-thirds-h1"></div><div class="ph-thirds-h2"></div>
          <div class="ph-thirds-v1"></div><div class="ph-thirds-v2"></div>
        </div>
      `);
    }
    if (toolMode === "selective" || activeModule === "local") {
      edits.selectivePoints.forEach((pt, idx) => {
        const sel = idx === activeSelIdx;
        parts.push(`
          <div class="ph-upoint ${sel ? "is-active" : ""}" data-uidx="${idx}" style="left:${pt.x * 100}%;top:${pt.y * 100}%">
            <span>${idx + 1}</span>
          </div>
        `);
      });
      edits.healSpots.forEach((sp) => {
        parts.push(`<div class="ph-heal-dot" style="left:${sp.x * 100}%;top:${sp.y * 100}%"></div>`);
      });
    }
    overlayEl.innerHTML = parts.join("");
  }

  // Interactive Overlay Pointer Events (Split Slider / Crop Drag / Selective Point / Spot Heal)
  let ptrAction: "none" | "split" | "crop" = "none";
  let cropStart = { x: 0, y: 0 };

  frameEl.addEventListener("pointerdown", (e) => {
    const r = canvas.getBoundingClientRect();
    const nx = Math.min(1, Math.max(0, (e.clientX - r.left) / Math.max(1, r.width)));
    const ny = Math.min(1, Math.max(0, (e.clientY - r.top) / Math.max(1, r.height)));

    if ((e.target as HTMLElement).closest(".ph-split-line")) {
      ptrAction = "split";
      frameEl.setPointerCapture(e.pointerId);
      return;
    }

    if (toolMode === "crop") {
      ptrAction = "crop";
      cropStart = { x: nx, y: ny };
      frameEl.setPointerCapture(e.pointerId);
      return;
    }

    if (toolMode === "selective") {
      const clickedIdx = (e.target as HTMLElement).closest<HTMLElement>("[data-uidx]")?.dataset.uidx;
      if (clickedIdx !== undefined) {
        activeSelIdx = Number(clickedIdx);
        renderPreview();
        renderInspector();
        return;
      }
      mutate((d) => {
        d.selectivePoints.push({ x: nx, y: ny, radius: 0.28, brightness: 18, contrast: 12, saturation: 18, structure: 15 });
      });
      activeSelIdx = edits.selectivePoints.length - 1;
      renderPreview();
      renderInspector();
      return;
    }

    if (toolMode === "heal") {
      if (e.altKey) {
        healSourceNorm = { x: nx, y: ny };
        container.querySelector<HTMLElement>("#ph-mode-hint")!.textContent = "Heal source set — click spot to heal";
        return;
      }
      const srcPt = healSourceNorm ?? {
        x: Math.min(0.95, Math.max(0.05, nx + 0.08)),
        y: Math.min(0.95, Math.max(0.05, ny - 0.06)),
      };
      mutate((d) => {
        d.healSpots.push({ x: nx, y: ny, sourceX: srcPt.x, sourceY: srcPt.y, radius: healBrushSize });
      });
    }
  });

  frameEl.addEventListener("pointermove", (e) => {
    if (ptrAction === "none") return;
    const r = canvas.getBoundingClientRect();
    const nx = Math.min(1, Math.max(0, (e.clientX - r.left) / Math.max(1, r.width)));
    const ny = Math.min(1, Math.max(0, (e.clientY - r.top) / Math.max(1, r.height)));
    if (ptrAction === "split") {
      splitFrac = Math.min(0.96, Math.max(0.04, nx));
      renderPreview();
    } else if (ptrAction === "crop") {
      let x0 = Math.min(cropStart.x, nx);
      let y0 = Math.min(cropStart.y, ny);
      let w = Math.max(0.05, Math.abs(nx - cropStart.x));
      let h = Math.max(0.05, Math.abs(ny - cropStart.y));
      if (cropAspect) {
        const imgAspect = canvas.width / Math.max(1, canvas.height);
        h = (w * imgAspect) / cropAspect;
        if (y0 + h > 1) {
          h = 1 - y0;
          w = (h * cropAspect) / imgAspect;
        }
      }
      edits.crop = { x: x0, y: y0, width: Math.min(1 - x0, w), height: Math.min(1 - y0, h) };
      renderCanvasOverlay();
    }
  });

  frameEl.addEventListener("pointerup", () => {
    if (ptrAction === "crop") {
      pushUndo();
      toolMode = "view";
      renderPreview();
      renderInspector();
    }
    ptrAction = "none";
  });

  // Trackpad Pinch Zoom
  stageEl.addEventListener(
    "wheel",
    (e) => {
      if (!e.ctrlKey && !e.metaKey) return;
      e.preventDefault();
      const factor = Math.exp(-e.deltaY * 0.01);
      zoom = Math.min(5, Math.max(0.4, zoom * factor));
      frameEl.style.transform = `scale(${zoom})`;
      container.querySelector<HTMLElement>("#ph-mode-hint")!.textContent = `${Math.round(zoom * 100)}%`;
    },
    { passive: false },
  );

  function sliderHtml(id: string, label: string, val: number, min: number, max: number) {
    return `
      <div class="ph-slider-row">
        <div class="ph-slider-head"><span>${label}</span><span class="ph-val" data-val-for="${id}">${Math.round(val)}</span></div>
        <input class="ph-range" type="range" min="${min}" max="${max}" value="${val}" data-key="${id}" />
      </div>
    `;
  }

  function wireSliders(scope: HTMLElement, onGetSet: (key: string, v: number) => void) {
    scope.querySelectorAll<HTMLInputElement>("input[data-key]").forEach((inp) => {
      let pushed = false;
      inp.onpointerdown = () => { pushed = false; };
      inp.oninput = () => {
        if (!pushed) { pushUndo(); pushed = true; }
        const v = Number(inp.value);
        scope.querySelector<HTMLElement>(`[data-val-for="${inp.dataset.key}"]`)!.textContent = String(Math.round(v));
        previewSlider(() => onGetSet(inp.dataset.key!, v));
      };
      inp.ondblclick = () => {
        pushUndo();
        const def = inp.dataset.key === "vignetteMidpoint" ? 50 : 0;
        inp.value = String(def);
        scope.querySelector<HTMLElement>(`[data-val-for="${inp.dataset.key}"]`)!.textContent = String(def);
        previewSlider(() => onGetSet(inp.dataset.key!, def));
      };
    });
  }

  function renderToneCurveSvg(): string {
    const c = edits.adjust.curve;
    const pts = [
      { k: "blacks", x: 0, y: 100 - Math.min(100, Math.max(0, c.blacks * 0.4 + 0)) },
      { k: "shadows", x: 25, y: 100 - (25 + c.shadows * 0.25) },
      { k: "midtones", x: 50, y: 100 - (50 + c.midtones * 0.28) },
      { k: "highlights", x: 75, y: 100 - (75 + c.highlights * 0.25) },
      { k: "whites", x: 100, y: 100 - Math.min(100, Math.max(0, 100 + c.whites * 0.4)) },
    ];
    const poly = pts.map((p) => `${p.x},${p.y}`).join(" ");
    return `
      <div class="ph-curve-card">
        <div class="ph-slider-head">
          <span>Tone Curve (Drag nodes)</span>
          <button class="pc-subbtn" id="ph-curve-reset">Reset</button>
        </div>
        <svg viewBox="-6 -6 112 112" class="ph-curve-svg" id="ph-curve-svg">
          <line x1="0" y1="25" x2="100" y2="25" stroke="rgba(255,255,255,0.08)" />
          <line x1="0" y1="50" x2="100" y2="50" stroke="rgba(255,255,255,0.08)" />
          <line x1="0" y1="75" x2="100" y2="75" stroke="rgba(255,255,255,0.08)" />
          <line x1="25" y1="0" x2="25" y2="100" stroke="rgba(255,255,255,0.08)" />
          <line x1="50" y1="0" x2="50" y2="100" stroke="rgba(255,255,255,0.08)" />
          <line x1="75" y1="0" x2="75" y2="100" stroke="rgba(255,255,255,0.08)" />
          <line x1="0" y1="100" x2="100" y2="0" stroke="rgba(255,255,255,0.18)" stroke-dasharray="3 3" />
          <polyline points="${poly}" fill="none" stroke="#F23A62" stroke-width="2" />
          ${pts.map((p) => `<circle cx="${p.x}" cy="${p.y}" r="4.2" fill="#FFFFFF" stroke="#F23A62" stroke-width="1.8" data-cnode="${p.k}" style="cursor:ns-resize" />`).join("")}
        </svg>
      </div>
    `;
  }

  function renderInspector() {
    container.querySelectorAll<HTMLButtonElement>("[data-mod]").forEach((b) => {
      b.classList.toggle("is-active", b.dataset.mod === activeModule);
    });
    const a = edits.adjust;

    if (activeModule === "light") {
      panelBody.innerHTML = `
        ${sliderHtml("exposure", "Exposure", a.exposure, -100, 100)}
        ${sliderHtml("contrast", "Contrast", a.contrast, -100, 100)}
        ${sliderHtml("highlights", "Highlights", a.highlights, -100, 100)}
        ${sliderHtml("shadows", "Shadows", a.shadows, -100, 100)}
        ${sliderHtml("whites", "Whites", a.whites, -100, 100)}
        ${sliderHtml("blacks", "Blacks", a.blacks, -100, 100)}
        ${sliderHtml("brightness", "Brightness", a.brightness, -100, 100)}
        ${renderToneCurveSvg()}
      `;
      wireSliders(panelBody, (k, v) => { (edits.adjust as any)[k] = v; });

      const svg = panelBody.querySelector<SVGSVGElement>("#ph-curve-svg")!;
      let dragNode: keyof PhotoAdjust["curve"] | null = null;
      svg.querySelectorAll<SVGCircleElement>("[data-cnode]").forEach((node) => {
        node.onpointerdown = (e) => {
          pushUndo();
          dragNode = node.dataset.cnode as keyof PhotoAdjust["curve"];
          node.setPointerCapture(e.pointerId);
        };
        node.onpointermove = (e) => {
          if (!dragNode) return;
          const r = svg.getBoundingClientRect();
          const ny = Math.min(1, Math.max(0, (e.clientY - r.top) / Math.max(1, r.height)));
          const outVal = (1 - ny) * 100;
          const base = dragNode === "blacks" ? 0 : dragNode === "shadows" ? 25 : dragNode === "midtones" ? 50 : dragNode === "highlights" ? 75 : 100;
          edits.adjust.curve[dragNode] = Math.max(-100, Math.min(100, (outVal - base) * 3.5));
          renderPreview();
          renderInspector();
        };
        node.onpointerup = () => { dragNode = null; };
      });
      panelBody.querySelector("#ph-curve-reset")?.addEventListener("click", () => {
        mutate((d) => { d.adjust.curve = { blacks: 0, shadows: 0, midtones: 0, highlights: 0, whites: 0 }; });
      });
    } else if (activeModule === "color") {
      panelBody.innerHTML = `
        ${sliderHtml("warmth", "Temp (Warmth)", a.warmth, -100, 100)}
        ${sliderHtml("tint", "Tint", a.tint, -100, 100)}
        ${sliderHtml("vibrance", "Vibrance", a.vibrance, -100, 100)}
        ${sliderHtml("saturation", "Saturation", a.saturation, -100, 100)}
        <div class="ph-sec-title">HSL Color Mixer</div>
        <div class="ph-hsl-dots">
          ${HSL_COLORS.map((c, idx) => `<button class="ph-hsl-dot ${idx === activeColorIdx ? "is-active" : ""}" data-hidx="${idx}" style="background:${c.color}" title="${c.name}"></button>`).join("")}
        </div>
        ${sliderHtml("hslHue", `${HSL_COLORS[activeColorIdx].name} Hue`, a.hsl.hue[activeColorIdx], -100, 100)}
        ${sliderHtml("hslSat", `${HSL_COLORS[activeColorIdx].name} Sat`, a.hsl.saturation[activeColorIdx], -100, 100)}
        ${sliderHtml("hslLum", `${HSL_COLORS[activeColorIdx].name} Lum`, a.hsl.luminance[activeColorIdx], -100, 100)}
        <div class="ph-sec-title">Split Toning</div>
        ${sliderHtml("shadowHue", "Shadow Hue", a.shadowHue, 0, 360)}
        ${sliderHtml("shadowSat", "Shadow Sat", a.shadowSat, 0, 100)}
        ${sliderHtml("highlightHue", "Highlight Hue", a.highlightHue, 0, 360)}
        ${sliderHtml("highlightSat", "Highlight Sat", a.highlightSat, 0, 100)}
        ${sliderHtml("colorBalance", "Balance", a.colorBalance, -100, 100)}
      `;
      wireSliders(panelBody, (k, v) => {
        if (k === "hslHue") edits.adjust.hsl.hue[activeColorIdx] = v;
        else if (k === "hslSat") edits.adjust.hsl.saturation[activeColorIdx] = v;
        else if (k === "hslLum") edits.adjust.hsl.luminance[activeColorIdx] = v;
        else (edits.adjust as any)[k] = v;
      });
      panelBody.querySelectorAll<HTMLButtonElement>("[data-hidx]").forEach((b) => {
        b.onclick = () => { activeColorIdx = Number(b.dataset.hidx) as ColorChannelIdx; renderInspector(); };
      });
    } else if (activeModule === "effects") {
      panelBody.innerHTML = `
        ${sliderHtml("ambiance", "Ambiance (Snapseed)", a.ambiance, -100, 100)}
        ${sliderHtml("texture", "Texture", a.texture, -100, 100)}
        ${sliderHtml("clarity", "Clarity", a.clarity, -100, 100)}
        ${sliderHtml("dehaze", "Dehaze", a.dehaze, -100, 100)}
        ${sliderHtml("fade", "Matte Fade", a.fade, 0, 100)}
        ${sliderHtml("sharpness", "Sharpness", a.sharpness, 0, 100)}
        ${sliderHtml("noiseReduction", "Noise Reduction", a.noiseReduction, 0, 100)}
        ${sliderHtml("vignette", "Vignette", a.vignette, -100, 100)}
        ${sliderHtml("vignetteMidpoint", "Vignette Midpoint", a.vignetteMidpoint, 5, 95)}
        ${sliderHtml("grain", "Film Grain", a.grain, 0, 100)}
      `;
      wireSliders(panelBody, (k, v) => { (edits.adjust as any)[k] = v; });
    } else if (activeModule === "local") {
      const selPt = edits.selectivePoints[activeSelIdx];
      panelBody.innerHTML = `
        <div class="ph-sec-title">Snapseed Selective Control Points</div>
        <div style="display:flex;gap:6px">
          <button class="pc-btn ${toolMode === "selective" ? "pc-btn-primary" : "pc-btn-subtle"}" id="ph-mode-sel">+ Add U-Point</button>
          <button class="pc-btn ${toolMode === "heal" ? "pc-btn-primary" : "pc-btn-subtle"}" id="ph-mode-heal">🩹 Spot Heal</button>
        </div>
        ${
          toolMode === "selective"
            ? `<div class="muted" style="font-size:11px">Click anywhere on photo to place a Selective point.</div>`
            : toolMode === "heal"
              ? `<div class="muted" style="font-size:11px">Click blemish to heal (Alt+Click picks custom source).</div>
                 ${sliderHtml("healRadius", "Heal Brush Size", Math.round(healBrushSize * 100), 2, 18)}`
              : ""
        }
        ${
          selPt
            ? `
            <div class="ph-sec-title">Point #${activeSelIdx + 1}</div>
            ${sliderHtml("selRadius", "Radius", selPt.radius * 100, 8, 80)}
            ${sliderHtml("selBright", "Local Brightness", selPt.brightness, -100, 100)}
            ${sliderHtml("selCon", "Local Contrast", selPt.contrast, -100, 100)}
            ${sliderHtml("selSat", "Local Saturation", selPt.saturation, -100, 100)}
            <button class="pc-subbtn pc-subbtn-danger" id="ph-sel-del">Delete Point #${activeSelIdx + 1}</button>
          `
            : `<div class="muted" style="font-size:11px">Points placed: ${edits.selectivePoints.length} · Heal spots: ${edits.healSpots.length}</div>`
        }
        <div class="ph-sec-title">Cleanup & Export Matte</div>
        <div style="display:flex;gap:6px;flex-wrap:wrap">
          <button class="pc-subbtn" id="ph-heal-clear">Clear Heal Spots (${edits.healSpots.length})</button>
          <button class="pc-subbtn ${edits.cutout ? "is-active" : ""}" id="ph-cutout">Alpha PNG Export</button>
        </div>
      `;
      panelBody.querySelector("#ph-mode-sel")?.addEventListener("click", () => {
        toolMode = toolMode === "selective" ? "view" : "selective";
        renderInspector();
        renderCanvasOverlay();
      });
      panelBody.querySelector("#ph-mode-heal")?.addEventListener("click", () => {
        toolMode = toolMode === "heal" ? "view" : "heal";
        renderInspector();
        renderCanvasOverlay();
      });
      wireSliders(panelBody, (k, v) => {
        if (k === "healRadius") healBrushSize = v / 100;
        else if (selPt) {
          if (k === "selRadius") selPt.radius = v / 100;
          else if (k === "selBright") selPt.brightness = v;
          else if (k === "selCon") selPt.contrast = v;
          else if (k === "selSat") selPt.saturation = v;
        }
      });
      panelBody.querySelector("#ph-sel-del")?.addEventListener("click", () => {
        mutate((d) => { d.selectivePoints.splice(activeSelIdx, 1); });
        activeSelIdx = edits.selectivePoints.length - 1;
      });
      panelBody.querySelector("#ph-heal-clear")?.addEventListener("click", () => {
        mutate((d) => { d.healSpots = []; });
      });
      panelBody.querySelector("#ph-cutout")?.addEventListener("click", () => {
        mutate((d) => { d.cutout = !d.cutout; });
      });
    } else if (activeModule === "presets") {
      panelBody.innerHTML = `
        <div style="display:flex;gap:6px;margin-bottom:8px">
          <button class="pc-btn pc-btn-primary" id="ph-save-preset" style="flex:1">+ Save Custom Preset</button>
        </div>
        ${customPresets.length ? `<div class="ph-sec-title">Saved Custom Presets</div>
        <div class="ph-looks-grid">
          ${customPresets.map((p, idx) => `<button class="ph-look-pill" data-cpre="${idx}">${p.label} <span data-del-pre="${idx}" style="opacity:0.6">×</span></button>`).join("")}
        </div>` : ""}
        <div class="ph-sec-title">Film & Lightroom Looks</div>
        <div class="ph-looks-grid">
          ${BUILTIN_LOOKS.map((l) => `<button class="ph-look-pill" data-look="${l.id}">${l.label}</button>`).join("")}
        </div>
      `;
      panelBody.querySelector("#ph-save-preset")?.addEventListener("click", () => {
        const name = window.prompt("Custom Preset Name:", `Look ${customPresets.length + 1}`);
        if (!name?.trim()) return;
        customPresets.unshift({
          id: crypto.randomUUID(),
          label: name.trim(),
          adjust: JSON.parse(JSON.stringify(edits.adjust)),
        });
        saveCustomPresets(customPresets);
        renderInspector();
      });
      panelBody.querySelectorAll<HTMLButtonElement>("[data-cpre]").forEach((b) => {
        b.onclick = (e) => {
          const del = (e.target as HTMLElement).closest<HTMLElement>("[data-del-pre]");
          if (del) {
            customPresets.splice(Number(del.dataset.delPre), 1);
            saveCustomPresets(customPresets);
            renderInspector();
            return;
          }
          const pre = customPresets[Number(b.dataset.cpre)];
          if (pre) mutate((d) => { d.adjust = JSON.parse(JSON.stringify(pre.adjust)); });
        };
      });
      panelBody.querySelectorAll<HTMLButtonElement>("[data-look]").forEach((b) => {
        b.onclick = () => {
          const found = BUILTIN_LOOKS.find((l) => l.id === b.dataset.look);
          if (found) mutate((d) => { d.adjust = JSON.parse(JSON.stringify(found.adjust)); });
        };
      });
    } else {
      panelBody.innerHTML = `
        <div class="ph-sec-title">Transform & Orientation</div>
        <div style="display:flex;gap:6px;flex-wrap:wrap">
          <button class="pc-subbtn" id="ph-rl">↺ 90°</button>
          <button class="pc-subbtn" id="ph-rr">↻ 90°</button>
          <button class="pc-subbtn ${edits.flipH ? "is-active" : ""}" id="ph-fh">Flip H</button>
          <button class="pc-subbtn ${edits.flipV ? "is-active" : ""}" id="ph-fv">Flip V</button>
        </div>
        <div class="ph-sec-title">Perspective & Straighten</div>
        ${sliderHtml("straighten", "Straighten (°)", edits.straighten, -45, 45)}
        ${sliderHtml("perspectiveV", "Vertical Keystone", edits.perspectiveV, -80, 80)}
        ${sliderHtml("perspectiveH", "Horizontal Skew", edits.perspectiveH, -80, 80)}
        <div class="ph-sec-title">Crop Frame</div>
        <div style="display:flex;gap:6px;flex-wrap:wrap">
          <button class="pc-btn ${toolMode === "crop" ? "pc-btn-primary" : "pc-btn-subtle"}" id="ph-toggle-crop">${toolMode === "crop" ? "Done Crop" : "Draw Crop Box"}</button>
          ${edits.crop ? `<button class="pc-subbtn pc-subbtn-danger" id="ph-clear-crop">Clear Crop</button>` : ""}
        </div>
        <div style="display:flex;gap:4px;flex-wrap:wrap;margin-top:4px">
          ${[
            ["Free", null],
            ["1:1", 1],
            ["4:3", 4 / 3],
            ["16:9", 16 / 9],
            ["3:2", 1.5],
            ["4:5", 0.8],
          ]
            .map(([lbl, r]) => `<button class="pc-subbtn ${cropAspect === r ? "is-active" : ""}" data-aspect="${r ?? ""}">${lbl}</button>`)
            .join("")}
        </div>
        <div class="ph-sec-title">Export Resolution</div>
        <div style="display:flex;gap:5px;flex-wrap:wrap">
          ${[100, 75, 50, 25].map((pct) => `<button class="pc-subbtn ${Math.round(edits.scale * 100) === pct ? "is-active" : ""}" data-pct="${pct}">${pct}%</button>`).join("")}
          ${[3840, 1920, 1280, 1080].map((px) => `<button class="pc-subbtn" data-px="${px}">${px}px</button>`).join("")}
        </div>
      `;
      panelBody.querySelector("#ph-rl")?.addEventListener("click", () => mutate((d) => { d.rotation = (d.rotation + 270) % 360; }));
      panelBody.querySelector("#ph-rr")?.addEventListener("click", () => mutate((d) => { d.rotation = (d.rotation + 90) % 360; }));
      panelBody.querySelector("#ph-fh")?.addEventListener("click", () => mutate((d) => { d.flipH = !d.flipH; }));
      panelBody.querySelector("#ph-fv")?.addEventListener("click", () => mutate((d) => { d.flipV = !d.flipV; }));
      panelBody.querySelector("#ph-toggle-crop")?.addEventListener("click", () => {
        toolMode = toolMode === "crop" ? "view" : "crop";
        renderPreview();
        renderInspector();
      });
      panelBody.querySelector("#ph-clear-crop")?.addEventListener("click", () => mutate((d) => { d.crop = null; }));
      panelBody.querySelectorAll<HTMLButtonElement>("[data-aspect]").forEach((b) => {
        b.onclick = () => {
          cropAspect = b.dataset.aspect ? Number(b.dataset.aspect) : null;
          toolMode = "crop";
          if (!edits.crop) {
            edits.crop = { x: 0.1, y: 0.1, width: 0.8, height: 0.8 };
          }
          renderPreview();
          renderInspector();
        };
      });
      panelBody.querySelectorAll<HTMLButtonElement>("[data-pct]").forEach((b) => {
        b.onclick = () => mutate((d) => { d.scale = Number(b.dataset.pct) / 100; });
      });
      panelBody.querySelectorAll<HTMLButtonElement>("[data-px]").forEach((b) => {
        b.onclick = () => {
          const edge = Number(b.dataset.px);
          const swap = edits.rotation === 90 || edits.rotation === 270;
          const maxSide = Math.max(swap ? img.height : img.width, swap ? img.width : img.height);
          mutate((d) => { d.scale = Math.min(1, edge / maxSide); });
        };
      });
      wireSliders(panelBody, (k, v) => { (edits as any)[k] = v; });
    }
  }

  function runAutoTone() {
    const tmp = buildOrientedCanvas();
    const id = tmp.getContext("2d")!.getImageData(0, 0, tmp.width, tmp.height).data;
    let sumLum = 0;
    let sumR = 0;
    let sumG = 0;
    let sumB = 0;
    let lo = 0;
    let hi = 0;
    const n = id.length / 4;
    for (let i = 0; i < id.length; i += 4) {
      const r = id[i] / 255;
      const g = id[i + 1] / 255;
      const b = id[i + 2] / 255;
      const l = 0.2126 * r + 0.7152 * g + 0.0722 * b;
      sumLum += l;
      sumR += r;
      sumG += g;
      sumB += b;
      if (l < 0.18) lo++;
      if (l > 0.85) hi++;
    }
    const meanL = sumLum / Math.max(1, n);
    const expBoost = Math.max(-35, Math.min(40, (0.48 - meanL) * 115));
    const shadLift = lo / Math.max(1, n) > 0.18 ? 26 : 12;
    const highRec = hi / Math.max(1, n) > 0.12 ? -28 : -10;
    const rbCast = (sumB - sumR) / Math.max(1, n);
    const warmAuto = Math.max(-20, Math.min(20, rbCast * 90));
    const tintAuto = Math.max(-12, Math.min(12, ((sumR + sumB) * 0.5 - sumG) / Math.max(1, n) * 45));

    mutate((d) => {
      d.adjust.exposure = Math.round(expBoost);
      d.adjust.contrast = 14;
      d.adjust.highlights = highRec;
      d.adjust.shadows = shadLift;
      d.adjust.whites = 8;
      d.adjust.blacks = -8;
      d.adjust.vibrance = 16;
      d.adjust.clarity = 12;
      d.adjust.warmth = Math.round(warmAuto);
      d.adjust.tint = Math.round(tintAuto);
    });
  }

  // Wiring Header & Module Controls
  container.querySelectorAll<HTMLButtonElement>("[data-mod]").forEach((b) => {
    b.onclick = () => {
      activeModule = b.dataset.mod as InspectorModule;
      toolMode = activeModule === "crop" ? "crop" : "view";
      renderInspector();
      renderPreview();
    };
  });

  container.querySelector<HTMLButtonElement>("#ph-tl-close")!.onclick = () => { cleanup(); onClose(); };
  container.querySelector<HTMLButtonElement>("#ph-tl-min")!.onclick = () => void invoke("minimize_orb_window");
  container.querySelector<HTMLButtonElement>("#ph-tl-full")!.onclick = () => void invoke("toggle_editor_fullscreen");
  container.querySelector<HTMLElement>("#ph-topbar")!.ondblclick = (e) => {
    if ((e.target as HTMLElement).closest("button,select")) return;
    void invoke("toggle_editor_fullscreen");
  };

  undoBtn.onclick = () => {
    const prev = undoStack.pop();
    if (prev) { redoStack.push(cloneEdits(edits)); edits = prev; syncHistoryButtons(); renderPreview(); renderInspector(); }
  };
  redoBtn.onclick = () => {
    const next = redoStack.pop();
    if (next) { undoStack.push(cloneEdits(edits)); edits = next; syncHistoryButtons(); renderPreview(); renderInspector(); }
  };
  container.querySelector<HTMLButtonElement>("#ph-auto")!.onclick = runAutoTone;
  container.querySelector<HTMLButtonElement>("#ph-copy")!.onclick = () => {
    localStorage.setItem(CLIPBOARD_KEY, JSON.stringify(edits.adjust));
    container.querySelector<HTMLElement>("#ph-mode-hint")!.textContent = "Copied edits to clipboard";
  };
  container.querySelector<HTMLButtonElement>("#ph-paste")!.onclick = () => {
    const raw = localStorage.getItem(CLIPBOARD_KEY);
    if (!raw) return;
    try {
      const parsed = JSON.parse(raw) as PhotoAdjust;
      mutate((d) => { d.adjust = parsed; });
    } catch {
      // ignore invalid clipboard
    }
  };
  container.querySelector<HTMLButtonElement>("#ph-split")!.onclick = (e) => {
    splitCompare = !splitCompare;
    (e.currentTarget as HTMLElement).classList.toggle("is-active", splitCompare);
    renderPreview();
  };
  container.querySelector<HTMLButtonElement>("#ph-clip-btn")!.onclick = (e) => {
    showClipAlerts = !showClipAlerts;
    (e.currentTarget as HTMLElement).classList.toggle("is-active", showClipAlerts);
    renderPreview();
  };
  const cmpBtn = container.querySelector<HTMLButtonElement>("#ph-compare")!;
  cmpBtn.onmousedown = () => { comparing = true; renderPreview(); };
  cmpBtn.onmouseup = cmpBtn.onmouseleave = () => { comparing = false; renderPreview(); };

  container.querySelector<HTMLButtonElement>("#ph-reset")!.onclick = () => {
    edits = defaultEdits();
    undoStack = [];
    redoStack = [];
    syncHistoryButtons();
    renderPreview();
    renderInspector();
  };

  container.querySelector<HTMLButtonElement>("#ph-zout")!.onclick = () => { zoom = Math.max(0.4, zoom - 0.25); frameEl.style.transform = `scale(${zoom})`; };
  container.querySelector<HTMLButtonElement>("#ph-zfit")!.onclick = () => { zoom = 1; frameEl.style.transform = `scale(1)`; };
  container.querySelector<HTMLButtonElement>("#ph-zin")!.onclick = () => { zoom = Math.min(5, zoom + 0.25); frameEl.style.transform = `scale(${zoom})`; };

  container.querySelector<HTMLSelectElement>("#ph-fmt")!.onchange = (e) => {
    const v = (e.target as HTMLSelectElement).value;
    edits.format = v || null;
  };
  container.querySelector<HTMLSelectElement>("#ph-qual")!.onchange = (e) => {
    edits.quality = Number((e.target as HTMLSelectElement).value);
  };

  container.querySelector<HTMLButtonElement>("#ph-save")!.onclick = async () => {
    if (saving) return;
    saving = true;
    const btn = container.querySelector<HTMLButtonElement>("#ph-save")!;
    btn.textContent = "Exporting…";
    try {
      const out = await invoke<string>("apply_photo_edits", {
        payload: { path: filePath, toDownloads, ...edits },
      });
      cleanup();
      onSaved(out);
    } catch (err) {
      btn.textContent = "Export";
      saving = false;
      alert(String(err));
    }
  };

  const onKeyDown = (e: KeyboardEvent) => {
    if (destroyed) return;
    const mod = e.metaKey || e.ctrlKey;
    if (mod && e.shiftKey && e.key.toLowerCase() === "f") {
      e.preventDefault();
      void invoke("toggle_editor_fullscreen");
    } else if (mod && e.key.toLowerCase() === "z") {
      e.preventDefault();
      if (e.shiftKey) redoBtn.click(); else undoBtn.click();
    } else if (e.code === "Space" && !["INPUT", "SELECT"].includes((e.target as HTMLElement)?.tagName)) {
      e.preventDefault();
      if (!comparing) { comparing = true; renderPreview(); }
    }
  };
  const onKeyUp = (e: KeyboardEvent) => {
    if (e.code === "Space" && comparing) { comparing = false; renderPreview(); }
  };
  window.addEventListener("keydown", onKeyDown);
  window.addEventListener("keyup", onKeyUp);
  let unlistenFs: UnlistenFn | null = null;
  void listen<boolean>("sazzle://fullscreen-changed", () => {}).then((fn) => { unlistenFs = fn; });

  function cleanup() {
    destroyed = true;
    window.removeEventListener("keydown", onKeyDown);
    window.removeEventListener("keyup", onKeyUp);
    if (unlistenFs) unlistenFs();
  }

  renderPreview();
  renderInspector();
}
