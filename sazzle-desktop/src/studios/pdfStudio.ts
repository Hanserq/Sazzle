import { invoke } from "@tauri-apps/api/core";
import { listen, type UnlistenFn } from "@tauri-apps/api/event";
import { open } from "@tauri-apps/plugin-dialog";
import { PDFDocument, rgb, degrees, StandardFonts, type PDFFont } from "pdf-lib";
import * as pdfjsLib from "pdfjs-dist";
import pdfWorkerUrl from "pdfjs-dist/build/pdf.worker.min.mjs?url";

pdfjsLib.GlobalWorkerOptions.workerSrc = pdfWorkerUrl;

export interface PdfStudioHandle {
  addTabs: (paths: string[]) => Promise<void>;
}

type CraftMode = "all" | "read" | "edit" | "annotate" | "organize" | "protect" | "esign";
type InspectorTab = "comments" | "bookmarks" | "meta" | "export";
type PdfTool =
  | "select"
  | "hand"
  | "highlight"
  | "underline"
  | "strikeout"
  | "text"
  | "note"
  | "draw"
  | "line"
  | "arrow"
  | "box"
  | "oval"
  | "stamp"
  | "redact"
  | "whiteout"
  | "crop"
  | "check"
  | "date"
  | "sign"
  | "erase";

type MarkStatus = "open" | "resolved" | "accepted" | "rejected";

interface MarkReply {
  author: string;
  text: string;
  at: string;
}

interface PdfMark {
  id: string;
  pageIndex: number;
  kind: Exclude<PdfTool, "select" | "hand" | "erase" | "crop">;
  x: number;
  y: number;
  w: number;
  h: number;
  color: string;
  thickness: number;
  fontSize?: number;
  text?: string;
  points?: Array<{ x: number; y: number }>;
  sigDataUrl?: string;
  author?: string;
  status?: MarkStatus;
  replies?: MarkReply[];
}

interface BookmarkEntry {
  title: string;
  pageIndex: number;
  level: number;
  custom?: boolean;
}

interface PdfTabState {
  id: string;
  filePath: string;
  fileName: string;
  bytes: Uint8Array;
  pdfDoc: PDFDocument;
  pdfJsDoc: pdfjsLib.PDFDocumentProxy;
  pageIndex: number;
  zoom: number;
  fitMode: "manual" | "fit-width" | "fit-page";
  marks: PdfMark[];
  undoStack: PdfMark[][];
  redoStack: PdfMark[][];
  selectedMarkId: string | null;
  selectedPages: Set<number>;
  bookmarks: BookmarkEntry[];
  thumbs: Map<number, string>;
  dirty: boolean;
  loading?: boolean;
}

const SIG_STORE_KEY = "sazzle.pdf.signatures.v1";
const THEME_STORE_KEY = "sazzle.pdf.theme.v1";
const STAMP_LABELS = ["APPROVED", "CONFIDENTIAL", "DRAFT", "FINAL", "URGENT", "VERIFIED"];

function uint8ToBase64(bytes: Uint8Array): string {
  const chunk = 0x8000;
  let binary = "";
  for (let i = 0; i < bytes.length; i += chunk) {
    const sub = bytes.subarray(i, i + chunk);
    binary += String.fromCharCode(...sub);
  }
  return btoa(binary);
}

function base64ToUint8(b64: string): Uint8Array {
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

function hexToRgbNorm(hex: string): [number, number, number] {
  const clean = hex.replace("#", "");
  const full =
    clean.length === 3
      ? clean
          .split("")
          .map((c) => c + c)
          .join("")
      : clean;
  const num = parseInt(full, 16) || 0x111111;
  return [((num >> 16) & 255) / 255, ((num >> 8) & 255) / 255, (num & 255) / 255];
}

function cloneMarks(marks: PdfMark[]): PdfMark[] {
  return JSON.parse(JSON.stringify(marks)) as PdfMark[];
}

function loadSignatureVault(): string[] {
  try {
    const raw = localStorage.getItem(SIG_STORE_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed) ? parsed.filter((x) => typeof x === "string") : [];
  } catch {
    return [];
  }
}

function saveSignatureVault(sigs: string[]) {
  try {
    localStorage.setItem(SIG_STORE_KEY, JSON.stringify(sigs.slice(0, 12)));
  } catch {
    // ignore storage quota errors
  }
}

function escapeHtml(text: string): string {
  return text
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");
}

async function extractBookmarks(doc: pdfjsLib.PDFDocumentProxy): Promise<BookmarkEntry[]> {
  const out: BookmarkEntry[] = [];
  try {
    const outline = await doc.getOutline();
    if (!outline) return out;
    const walk = async (items: typeof outline, level: number) => {
      for (const item of items) {
        let pageIndex = 0;
        try {
          let dest = item.dest;
          if (typeof dest === "string") {
            dest = await doc.getDestination(dest);
          }
          if (Array.isArray(dest) && dest[0]) {
            pageIndex = await doc.getPageIndex(dest[0] as any);
          }
        } catch {
          pageIndex = 0;
        }
        out.push({ title: item.title || "Untitled", pageIndex, level });
        if (item.items?.length && out.length < 150) {
          await walk(item.items, level + 1);
        }
      }
    };
    await walk(outline, 0);
  } catch {
    // PDF without readable outline
  }
  return out;
}

async function loadTabFromPath(filePath: string): Promise<PdfTabState> {
  const fileName = filePath.split(/[\\/]/).pop() ?? "Document.pdf";
  const b64 = await invoke<string>("read_file_base64", { path: filePath });
  const bytes = base64ToUint8(b64);
  const pdfDoc = await PDFDocument.load(bytes, { ignoreEncryption: true });
  const pdfJsDoc = await pdfjsLib.getDocument({ data: bytes.slice() }).promise;
  const bookmarks = await extractBookmarks(pdfJsDoc);
  return {
    id: crypto.randomUUID(),
    filePath,
    fileName,
    bytes,
    pdfDoc,
    pdfJsDoc,
    pageIndex: 0,
    zoom: 1.12,
    fitMode: "manual",
    marks: [],
    undoStack: [],
    redoStack: [],
    selectedMarkId: null,
    selectedPages: new Set([0]),
    bookmarks,
    thumbs: new Map(),
    dirty: false,
  };
}

export function mountPdfStudio(
  container: HTMLElement,
  initialPaths: string[],
  toDownloads: boolean,
  onSaved: (outPath: string) => void,
  onClose: () => void,
): PdfStudioHandle {
  const tabs: PdfTabState[] = [];
  let activeTabId: string | null = null;
  let theme: "dark" | "light" =
    localStorage.getItem(THEME_STORE_KEY) === "light" ? "light" : "dark";
  let mode: CraftMode = "all";
  let tool: PdfTool = "select";
  let inkColor = "#F23A62";
  let thickness = 2.5;
  let fontSize = 14;
  let activeStamp = STAMP_LABELS[0];
  let showLeftDrawer = true;
  let showRightInspector = false;
  let inspectorTab: InspectorTab = "comments";
  let commentFilter: "all" | "open" = "all";
  let isFullscreen = false;
  let signatures = loadSignatureVault();
  let activeSigIdx = 0;
  let searchQuery = "";
  let searchMatches: Array<{ pageIndex: number; snippet: string }> = [];
  let searchCursor = 0;
  let showSearchBar = false;
  let showCmdPalette = false;
  let toastText = "";
  let toastTimer: number | null = null;
  let zoomDebounceTimer: number | null = null;
  let destroyed = false;

  const activeTab = () => tabs.find((t) => t.id === activeTabId) ?? tabs[0] ?? null;

  function showToast(msg: string) {
    toastText = msg;
    const badge = container.querySelector<HTMLElement>("#pc-status-pill");
    if (badge) {
      badge.textContent = msg;
      badge.classList.add("is-visible");
    }
    if (toastTimer) window.clearTimeout(toastTimer);
    toastTimer = window.setTimeout(() => {
      toastText = "";
      if (badge) badge.classList.remove("is-visible");
    }, 2600);
  }

  function pushUndo(tab: PdfTabState) {
    tab.undoStack.push(cloneMarks(tab.marks));
    if (tab.undoStack.length > 40) tab.undoStack.shift();
    tab.redoStack = [];
    tab.dirty = true;
  }

  function undo() {
    const tab = activeTab();
    if (!tab || !tab.undoStack.length) return;
    tab.redoStack.push(cloneMarks(tab.marks));
    tab.marks = tab.undoStack.pop()!;
    tab.selectedMarkId = null;
    drawMarksOverlay();
    renderInspector();
    renderTabStrip();
  }

  function redo() {
    const tab = activeTab();
    if (!tab || !tab.redoStack.length) return;
    tab.undoStack.push(cloneMarks(tab.marks));
    tab.marks = tab.redoStack.pop()!;
    tab.selectedMarkId = null;
    drawMarksOverlay();
    renderInspector();
    renderTabStrip();
  }

  async function rebuildTabDocument(tab: PdfTabState, resetMarksOnPages?: boolean) {
    const saved = await tab.pdfDoc.save();
    tab.bytes = saved;
    tab.pdfJsDoc = await pdfjsLib.getDocument({ data: saved.slice() }).promise;
    tab.thumbs.clear();
    if (tab.pageIndex >= tab.pdfDoc.getPageCount()) {
      tab.pageIndex = Math.max(0, tab.pdfDoc.getPageCount() - 1);
    }
    if (resetMarksOnPages) {
      tab.marks = tab.marks.filter((m) => m.pageIndex < tab.pdfDoc.getPageCount());
    }
    tab.dirty = true;
    renderTabStrip();
    await renderWorkspace();
  }

  function renderThemeClass() {
    const rootEl = container.querySelector<HTMLElement>(".pc-studio");
    if (rootEl) {
      rootEl.classList.toggle("is-light", theme === "light");
    }
  }

  container.innerHTML = `
    <div class="pc-studio ${theme === "light" ? "is-light" : ""}">
      <div class="pc-topbar" id="pc-topbar" data-tauri-drag-region>
        <div class="pc-traffic">
          <button class="tl-btn tl-close" id="pc-tl-close" title="Close Studio"><span>×</span></button>
          <button class="tl-btn tl-min" id="pc-tl-min" title="Minimize"><span>−</span></button>
          <button class="tl-btn tl-full" id="pc-tl-full" title="Fullscreen (⌃⌘F)"><span>+</span></button>
        </div>
        <button class="pc-icon-btn" id="pc-toggle-left" title="Toggle Tools & Pages Drawer">☰</button>
        <div class="pc-tabs" id="pc-tabs" data-tauri-drag-region></div>
        <button class="pc-add-tab" id="pc-add-tab" title="Open another PDF tab">＋ Open</button>
        <div class="pc-status-pill" id="pc-status-pill"></div>
        <div class="pc-top-actions">
          <button class="pc-icon-btn" id="pc-theme-btn" title="Toggle Dark / Light Craft">${theme === "light" ? "☾" : "☀"}</button>
          <button class="pc-icon-btn" id="pc-search-btn" title="Search text (Ctrl+F)">⌕</button>
          <button class="pc-icon-btn" id="pc-cmd-btn" title="Command Palette (Ctrl+K)">⌘K</button>
          <button class="pc-icon-btn" id="pc-insp-btn" title="Inspector (Comments, Bookmarks, Export)">◫</button>
          <button class="pc-btn pc-btn-subtle" id="pc-overwrite-btn" title="Overwrite original PDF">Overwrite</button>
          <button class="pc-btn pc-btn-primary" id="pc-save-btn" title="Save compressed copy (Ctrl+S)">Save Copy</button>
        </div>
      </div>

      <div class="pc-ribbon">
        <div class="pc-modes" id="pc-modes">
          <button class="pc-mode-tab is-active" data-mode="all">All tools</button>
          <button class="pc-mode-tab" data-mode="read">Read</button>
          <button class="pc-mode-tab" data-mode="edit">Edit</button>
          <button class="pc-mode-tab" data-mode="annotate">Annotate</button>
          <button class="pc-mode-tab" data-mode="organize">Organize</button>
          <button class="pc-mode-tab" data-mode="protect">Protect</button>
          <button class="pc-mode-tab" data-mode="esign">E-Sign</button>
        </div>
        <div class="pc-subtools" id="pc-subtools"></div>
      </div>

      <div class="pc-searchbar" id="pc-searchbar" style="display:none">
        <input class="pc-search-input" id="pc-search-input" placeholder="Find text across all pages…" />
        <span class="pc-search-count" id="pc-search-count">0 matches</span>
        <button class="pc-icon-btn" id="pc-search-prev">↑</button>
        <button class="pc-icon-btn" id="pc-search-next">↓</button>
        <button class="pc-icon-btn" id="pc-search-close">✕</button>
      </div>

      <div class="pc-body">
        <aside class="pc-left-drawer" id="pc-left-drawer">
          <div class="pc-drawer-tabs">
            <button class="pc-dtab is-active" id="pc-dtab-tools">All tools</button>
            <button class="pc-dtab" id="pc-dtab-pages">Thumbnails</button>
          </div>
          <div class="pc-drawer-content" id="pc-drawer-content"></div>
        </aside>

        <main class="pc-stage" id="pc-stage">
          <div class="pc-viewport" id="pc-viewport">
            <div class="pc-empty-state" id="pc-empty" style="display:none">
              <div style="font-size:28px">📄</div>
              <div style="font-weight:700;font-size:15px">No PDF Open</div>
              <button class="pc-btn pc-btn-primary" id="pc-empty-open">Open PDFs…</button>
            </div>
            <div class="pc-paper-wrap" id="pc-paper-wrap">
              <canvas id="pc-canvas"></canvas>
              <svg class="pc-overlay" id="pc-overlay"></svg>
            </div>
            <div class="pc-organize-grid" id="pc-organize-grid" style="display:none"></div>
          </div>

          <div class="pc-bottom-dock" id="pc-bottom-dock"></div>
          <div class="pc-page-pill" id="pc-page-pill">
            <button class="pc-pill-btn" id="pc-prev-pg">‹</button>
            <span id="pc-pg-label">1 / 1</span>
            <button class="pc-pill-btn" id="pc-next-pg">›</button>
            <div class="pc-pill-sep"></div>
            <button class="pc-pill-btn" id="pc-zoom-out">−</button>
            <button class="pc-pill-btn" id="pc-zoom-label" title="Fit width">112%</button>
            <button class="pc-pill-btn" id="pc-zoom-in">+</button>
          </div>
        </main>

        <aside class="pc-inspector" id="pc-inspector" style="display:none">
          <div class="pc-insp-tabs">
            <button class="pc-itab is-active" data-itab="comments">Notes</button>
            <button class="pc-itab" data-itab="bookmarks">Outline</button>
            <button class="pc-itab" data-itab="meta">Meta</button>
            <button class="pc-itab" data-itab="export">Export</button>
          </div>
          <div class="pc-insp-body" id="pc-insp-body"></div>
        </aside>
      </div>
    </div>
  `;

  let drawerView: "tools" | "pages" = "tools";
  const tabsEl = container.querySelector<HTMLElement>("#pc-tabs")!;
  const subtoolsEl = container.querySelector<HTMLElement>("#pc-subtools")!;
  const drawerEl = container.querySelector<HTMLElement>("#pc-left-drawer")!;
  const drawerContentEl = container.querySelector<HTMLElement>("#pc-drawer-content")!;
  const viewportEl = container.querySelector<HTMLElement>("#pc-viewport")!;
  const paperWrap = container.querySelector<HTMLElement>("#pc-paper-wrap")!;
  const orgGridEl = container.querySelector<HTMLElement>("#pc-organize-grid")!;
  const emptyEl = container.querySelector<HTMLElement>("#pc-empty")!;
  const canvasEl = container.querySelector<HTMLCanvasElement>("#pc-canvas")!;
  const overlayEl = container.querySelector<SVGSVGElement>("#pc-overlay")!;
  const dockEl = container.querySelector<HTMLElement>("#pc-bottom-dock")!;
  const pgLabelEl = container.querySelector<HTMLElement>("#pc-pg-label")!;
  const zoomLabelEl = container.querySelector<HTMLElement>("#pc-zoom-label")!;
  const inspectorEl = container.querySelector<HTMLElement>("#pc-inspector")!;
  const inspBodyEl = container.querySelector<HTMLElement>("#pc-insp-body")!;
  const ctx = canvasEl.getContext("2d")!;

  function renderTabStrip() {
    tabsEl.innerHTML = tabs
      .map((t) => {
        const active = t.id === activeTab()?.id;
        return `
          <div class="pc-tab ${active ? "is-active" : ""}" data-tab="${t.id}" title="${escapeHtml(t.filePath)}">
            <span class="pc-tab-name">${escapeHtml(t.fileName)}</span>
            ${t.dirty ? `<span class="pc-tab-dirty" title="Unsaved changes"></span>` : ""}
            <button class="pc-tab-x" data-close-tab="${t.id}" title="Close tab">×</button>
          </div>
        `;
      })
      .join("");

    tabsEl.querySelectorAll<HTMLElement>(".pc-tab").forEach((el) => {
      el.onclick = (e) => {
        if ((e.target as HTMLElement).closest("[data-close-tab]")) return;
        activeTabId = el.dataset.tab!;
        void renderWorkspace();
        renderTabStrip();
        renderInspector();
      };
    });

    tabsEl.querySelectorAll<HTMLButtonElement>("[data-close-tab]").forEach((btn) => {
      btn.onclick = async (e) => {
        e.stopPropagation();
        const tid = btn.dataset.closeTab!;
        const idx = tabs.findIndex((t) => t.id === tid);
        if (idx < 0) return;
        if (tabs[idx].dirty && !window.confirm(`Discard unsaved changes in ${tabs[idx].fileName}?`)) {
          return;
        }
        tabs.splice(idx, 1);
        if (activeTabId === tid) {
          activeTabId = tabs[Math.min(idx, tabs.length - 1)]?.id ?? null;
        }
        renderTabStrip();
        await renderWorkspace();
        renderInspector();
      };
    });
  }

  function renderSubtools() {
    const tab = activeTab();
    const redCount = tab ? tab.marks.filter((m) => m.kind === "redact").length : 0;
    const swHtml = ["#F23A62", "#FFCC00", "#2D81FF", "#22C55E", "#111111"]
      .map(
        (c) =>
          `<button class="pc-swatch ${inkColor.toUpperCase() === c ? "is-active" : ""}" style="background:${c}" data-swatch="${c}" title="${c}"></button>`,
      )
      .join("");

    const undoRedoHtml = `
      <button class="pc-subbtn" id="pc-undo" ${tab?.undoStack.length ? "" : "disabled"} title="Undo (Ctrl+Z)">↶</button>
      <button class="pc-subbtn" id="pc-redo" ${tab?.redoStack.length ? "" : "disabled"} title="Redo (Ctrl+Shift+Z)">↷</button>
    `;

    if (mode === "read") {
      subtoolsEl.innerHTML = `
        ${undoRedoHtml}
        <button class="pc-subbtn" id="pc-fit-w">Fit Width</button>
        <button class="pc-subbtn" id="pc-fit-p">Fit Page</button>
        <button class="pc-subbtn" id="pc-bm-add">★ Bookmark Page</button>
        <button class="pc-subbtn" data-act="search">Find Text (Ctrl+F)</button>
      `;
    } else if (mode === "edit") {
      subtoolsEl.innerHTML = `
        ${undoRedoHtml}
        <button class="pc-subbtn ${tool === "text" ? "is-active" : ""}" data-tool="text">T+ Text</button>
        <button class="pc-subbtn ${tool === "whiteout" ? "is-active" : ""}" data-tool="whiteout">⬜ Whiteout</button>
        <button class="pc-subbtn ${tool === "crop" ? "is-active" : ""}" data-tool="crop">⌖ Crop Page</button>
        <button class="pc-subbtn" id="pc-hf-bates">Header / Bates</button>
        <button class="pc-subbtn" id="pc-insert-blank">+ Blank Page</button>
        <button class="pc-subbtn" id="pc-insert-pdf">+ Merge PDF…</button>
      `;
    } else if (mode === "annotate") {
      subtoolsEl.innerHTML = `
        ${undoRedoHtml}
        <div class="pc-swatch-row">${swHtml}<input type="color" id="pc-color-pick" value="${inkColor}" class="pc-color-input" /></div>
        <select class="pc-select" id="pc-stroke-sel" title="Stroke / Size">
          ${[1.5, 2.5, 4, 6].map((v) => `<option value="${v}" ${thickness === v ? "selected" : ""}>${v}px</option>`).join("")}
        </select>
        <select class="pc-select" id="pc-stamp-sel" title="Stamp Label">
          ${STAMP_LABELS.map((l) => `<option value="${l}" ${activeStamp === l ? "selected" : ""}>${l}</option>`).join("")}
        </select>
        <button class="pc-subbtn ${tool === "stamp" ? "is-active" : ""}" data-tool="stamp">Place Stamp</button>
      `;
    } else if (mode === "organize") {
      const selCount = tab?.selectedPages.size ?? 0;
      subtoolsEl.innerHTML = `
        <button class="pc-subbtn" id="pc-org-all">All</button>
        <button class="pc-subbtn" id="pc-org-even">Even</button>
        <button class="pc-subbtn" id="pc-org-odd">Odd</button>
        <div class="pc-pill-sep"></div>
        <button class="pc-subbtn" id="pc-org-rotl">↺ Rotate Left</button>
        <button class="pc-subbtn" id="pc-org-rotr">↻ Rotate Right</button>
        <button class="pc-subbtn" id="pc-org-dup">Duplicate</button>
        <button class="pc-subbtn" id="pc-org-extract" ${selCount ? "" : "disabled"}>Extract (${selCount})</button>
        <button class="pc-subbtn pc-subbtn-danger" id="pc-org-del">Delete (${selCount})</button>
        <button class="pc-subbtn" id="pc-insert-pdf">+ Insert PDF…</button>
      `;
    } else if (mode === "protect") {
      subtoolsEl.innerHTML = `
        ${undoRedoHtml}
        <button class="pc-subbtn ${tool === "redact" ? "is-active" : ""}" data-tool="redact">█ Mark Redaction</button>
        <button class="pc-subbtn pc-subbtn-danger" id="pc-apply-redact" ${redCount ? "" : "disabled"}>Apply Redactions Permanently (${redCount})</button>
        <button class="pc-subbtn" id="pc-wm-btn">Watermark</button>
        <button class="pc-subbtn" id="pc-strip-meta">Strip Metadata</button>
        <button class="pc-subbtn" id="pc-flatten-btn">Flatten Marks</button>
      `;
    } else if (mode === "esign") {
      subtoolsEl.innerHTML = `
        ${undoRedoHtml}
        <button class="pc-subbtn pc-subbtn-accent" id="pc-sig-vault">✍ Signature Vault (${signatures.length})</button>
        <button class="pc-subbtn ${tool === "sign" ? "is-active" : ""}" data-tool="sign">Place Signature</button>
        <button class="pc-subbtn ${tool === "date" ? "is-active" : ""}" data-tool="date">Date</button>
        <button class="pc-subbtn ${tool === "check" ? "is-active" : ""}" data-tool="check">✓ Check</button>
      `;
    } else {
      subtoolsEl.innerHTML = `
        ${undoRedoHtml}
        <div class="pc-swatch-row">${swHtml}<input type="color" id="pc-color-pick" value="${inkColor}" class="pc-color-input" /></div>
        <button class="pc-subbtn" id="pc-rot-l">↺ 90°</button>
        <button class="pc-subbtn" id="pc-rot-r">↻ 90°</button>
        <button class="pc-subbtn" id="pc-hf-bates">Bates</button>
        <button class="pc-subbtn" id="pc-wm-btn">Watermark</button>
        ${redCount ? `<button class="pc-subbtn pc-subbtn-danger" id="pc-apply-redact">Apply Redact (${redCount})</button>` : ""}
        <button class="pc-subbtn" id="pc-sig-vault">Sign (${signatures.length})</button>
      `;
    }

    wireSubtoolEvents();
  }

  function renderDock() {
    const items: Array<{ id: PdfTool; label: string; icon: string }> = [
      { id: "select", label: "Select / Edit", icon: "↖" },
      { id: "hand", label: "Pan", icon: "✋" },
      { id: "highlight", label: "Highlight", icon: "🖍" },
      { id: "underline", label: "Underline", icon: "U̲" },
      { id: "strikeout", label: "Strike", icon: "S̶" },
      { id: "text", label: "Text", icon: "T" },
      { id: "note", label: "Note", icon: "💬" },
      { id: "draw", label: "Draw", icon: "✎" },
      { id: "line", label: "Line", icon: "╲" },
      { id: "arrow", label: "Arrow", icon: "↗" },
      { id: "box", label: "Box", icon: "▢" },
      { id: "oval", label: "Oval", icon: "◯" },
      { id: "stamp", label: "Stamp", icon: "🔖" },
      { id: "redact", label: "Redact", icon: "█" },
      { id: "sign", label: "Sign", icon: "✍" },
      { id: "erase", label: "Erase", icon: "⌫" },
    ];
    dockEl.innerHTML = items
      .map(
        (it) =>
          `<button class="pc-dock-btn ${tool === it.id ? "is-active" : ""}" data-tool="${it.id}" title="${it.label}">${it.icon}</button>`,
      )
      .join("");
    dockEl.querySelectorAll<HTMLButtonElement>("[data-tool]").forEach((b) => {
      b.onclick = () => selectTool(b.dataset.tool as PdfTool);
    });
  }

  function selectTool(next: PdfTool) {
    tool = next;
    if (mode === "organize") {
      mode = "all";
      updateModePills();
      void renderWorkspace();
    }
    if (next === "sign" && !signatures.length) {
      openSignatureModal();
    }
    renderDock();
    renderSubtools();
    updateCursor();
  }

  function updateCursor() {
    overlayEl.style.cursor =
      tool === "select"
        ? "default"
        : tool === "hand"
          ? "grab"
          : tool === "erase"
            ? "not-allowed"
            : "crosshair";
  }

  function renderLeftDrawer() {
    drawerEl.style.display = showLeftDrawer ? "flex" : "none";
    container.querySelector("#pc-dtab-tools")?.classList.toggle("is-active", drawerView === "tools");
    container.querySelector("#pc-dtab-pages")?.classList.toggle("is-active", drawerView === "pages");
    if (!showLeftDrawer) return;

    if (drawerView === "tools") {
      const sections: Array<{ title: string; items: Array<{ label: string; act: string; tone?: string }> }> = [
        {
          title: "View & Organize",
          items: [
            { label: "Organize Pages Grid", act: "mode:organize" },
            { label: "Rotate Page Right 90°", act: "rot-r" },
            { label: "Rotate Page Left 90°", act: "rot-l" },
            { label: "Insert Blank Page", act: "insert-blank" },
            { label: "Merge / Insert PDF…", act: "insert-pdf" },
            { label: "Crop Current Page", act: "tool:crop" },
          ],
        },
        {
          title: "Annotate & Sign",
          items: [
            { label: "Highlight Text", act: "tool:highlight" },
            { label: "Add Text Box", act: "tool:text" },
            { label: "Sticky Comment", act: "tool:note" },
            { label: "Freehand Ink", act: "tool:draw" },
            { label: "Place Signature", act: "tool:sign" },
            { label: "Signature Vault", act: "sig-vault" },
          ],
        },
        {
          title: "Edit & Protect",
          items: [
            { label: "Whiteout Cover", act: "tool:whiteout" },
            { label: "Header / Footer / Bates", act: "hf-bates" },
            { label: "Watermark Pages", act: "watermark" },
            { label: "Mark Redaction Box", act: "tool:redact", tone: "danger" },
            { label: "Apply Redactions", act: "apply-redact", tone: "danger" },
            { label: "Strip Metadata", act: "strip-meta" },
          ],
        },
        {
          title: "Convert & Optimize",
          items: [
            { label: "Compress PDF (Balanced)", act: "compress-pdf" },
            { label: "Export Page as PNG", act: "export-png" },
            { label: "Extract All Text (.txt)", act: "export-txt" },
          ],
        },
      ];
      drawerContentEl.innerHTML = sections
        .map(
          (sec) => `
          <div class="pc-tool-group">
            <div class="pc-tool-group-title">${sec.title}</div>
            ${sec.items
              .map(
                (it) =>
                  `<button class="pc-tool-row ${it.tone === "danger" ? "is-danger" : ""}" data-dact="${it.act}">${it.label}</button>`,
              )
              .join("")}
          </div>
        `,
        )
        .join("");
      drawerContentEl.querySelectorAll<HTMLButtonElement>("[data-dact]").forEach((btn) => {
        btn.onclick = () => void runCommandAction(btn.dataset.dact!);
      });
      return;
    }

    // Thumbnails drawer
    const tab = activeTab();
    if (!tab) {
      drawerContentEl.innerHTML = `<div class="muted" style="padding:12px">No document</div>`;
      return;
    }
    const count = tab.pdfDoc.getPageCount();
    drawerContentEl.innerHTML = Array.from({ length: count }, (_, i) => {
      const thumbUrl = tab.thumbs.get(i);
      const countMarks = tab.marks.filter((m) => m.pageIndex === i).length;
      return `
        <div class="pc-thumb-card ${i === tab.pageIndex ? "is-active" : ""}" data-pg="${i}">
          <div class="pc-thumb-img-box">
            ${thumbUrl ? `<img src="${thumbUrl}" />` : `<span class="pc-thumb-placeholder">Page ${i + 1}</span>`}
          </div>
          <div class="pc-thumb-meta">
            <span>Page ${i + 1}</span>
            ${countMarks ? `<span class="pc-mark-dot">${countMarks}</span>` : ""}
          </div>
        </div>
      `;
    }).join("");

    drawerContentEl.querySelectorAll<HTMLElement>("[data-pg]").forEach((el) => {
      el.onclick = () => {
        tab.pageIndex = Number(el.dataset.pg);
        if (mode === "organize") {
          mode = "read";
          updateModePills();
        }
        void renderWorkspace();
      };
    });

    void hydrateThumbs(tab, () => {
      if (drawerView === "pages" && showLeftDrawer && activeTab()?.id === tab.id) {
        renderLeftDrawer();
      }
    });
  }

  async function hydrateThumbs(tab: PdfTabState, onBatch: () => void) {
    const count = tab.pdfJsDoc.numPages;
    let added = false;
    for (let i = 0; i < count; i++) {
      if (destroyed || activeTab()?.id !== tab.id) return;
      if (tab.thumbs.has(i)) continue;
      try {
        const page = await tab.pdfJsDoc.getPage(i + 1);
        const vp = page.getViewport({ scale: 0.34 });
        const tc = document.createElement("canvas");
        tc.width = Math.max(1, Math.round(vp.width));
        tc.height = Math.max(1, Math.round(vp.height));
        const tctx = tc.getContext("2d")!;
        await page.render({ canvasContext: tctx, viewport: vp }).promise;
        tab.thumbs.set(i, tc.toDataURL("image/png"));
        added = true;
        if ((i + 1) % 3 === 0 || i === count - 1) {
          onBatch();
        }
      } catch {
        // ignore thumbnail error on corrupted page
      }
    }
    if (added) onBatch();
  }

  function updateModePills() {
    container.querySelectorAll<HTMLButtonElement>("[data-mode]").forEach((b) => {
      b.classList.toggle("is-active", b.dataset.mode === mode);
    });
  }

  function renderInspector() {
    inspectorEl.style.display = showRightInspector ? "flex" : "none";
    container.querySelectorAll<HTMLButtonElement>("[data-itab]").forEach((b) => {
      b.classList.toggle("is-active", b.dataset.itab === inspectorTab);
    });
    if (!showRightInspector) return;

    const tab = activeTab();
    if (!tab) {
      inspBodyEl.innerHTML = `<div class="muted">Open a PDF to inspect details.</div>`;
      return;
    }

    if (inspectorTab === "comments") {
      const list = tab.marks.filter((m) =>
        commentFilter === "open" ? (m.status ?? "open") === "open" : true,
      );
      inspBodyEl.innerHTML = `
        <div class="pc-insp-row">
          <button class="pc-subbtn ${commentFilter === "all" ? "is-active" : ""}" id="pc-cf-all">All (${tab.marks.length})</button>
          <button class="pc-subbtn ${commentFilter === "open" ? "is-active" : ""}" id="pc-cf-open">Open</button>
        </div>
        <div class="pc-comment-list">
          ${
            list.length
              ? list
                  .map(
                    (m) => `
                  <div class="pc-comment-card ${m.id === tab.selectedMarkId ? "is-active" : ""}" data-cid="${m.id}">
                    <div class="pc-comment-head">
                      <span class="pc-c-dot" style="background:${m.color}"></span>
                      <strong>${m.kind.toUpperCase()}</strong>
                      <span class="muted">p.${m.pageIndex + 1}</span>
                      <select class="pc-c-status" data-cstatus="${m.id}">
                        ${(["open", "resolved", "accepted", "rejected"] as MarkStatus[])
                          .map((st) => `<option value="${st}" ${(m.status ?? "open") === st ? "selected" : ""}>${st}</option>`)
                          .join("")}
                      </select>
                    </div>
                    ${m.text ? `<div class="pc-comment-text">${escapeHtml(m.text)}</div>` : ""}
                    ${(m.replies ?? [])
                      .map((r) => `<div class="pc-comment-reply"><strong>${escapeHtml(r.author)}:</strong> ${escapeHtml(r.text)}</div>`)
                      .join("")}
                    <div class="pc-comment-reply-row">
                      <input class="pc-input-sm" data-creply-in="${m.id}" placeholder="Add reply…" />
                      <button class="pc-subbtn" data-creply-btn="${m.id}">Send</button>
                    </div>
                  </div>
                `,
                  )
                  .join("")
              : `<div class="muted" style="padding:12px">No annotations match filter.</div>`
          }
        </div>
      `;
      inspBodyEl.querySelector<HTMLButtonElement>("#pc-cf-all")!.onclick = () => {
        commentFilter = "all";
        renderInspector();
      };
      inspBodyEl.querySelector<HTMLButtonElement>("#pc-cf-open")!.onclick = () => {
        commentFilter = "open";
        renderInspector();
      };
      inspBodyEl.querySelectorAll<HTMLElement>("[data-cid]").forEach((card) => {
        card.onclick = (e) => {
          if ((e.target as HTMLElement).closest("select,input,button")) return;
          const m = tab.marks.find((x) => x.id === card.dataset.cid);
          if (!m) return;
          tab.pageIndex = m.pageIndex;
          tab.selectedMarkId = m.id;
          void renderWorkspace();
          renderInspector();
        };
      });
      inspBodyEl.querySelectorAll<HTMLSelectElement>("[data-cstatus]").forEach((sel) => {
        sel.onchange = () => {
          const m = tab.marks.find((x) => x.id === sel.dataset.cstatus);
          if (m) {
            pushUndo(tab);
            m.status = sel.value as MarkStatus;
            renderTabStrip();
          }
        };
      });
      inspBodyEl.querySelectorAll<HTMLButtonElement>("[data-creply-btn]").forEach((btn) => {
        btn.onclick = () => {
          const id = btn.dataset.creplyBtn!;
          const inp = inspBodyEl.querySelector<HTMLInputElement>(`[data-creply-in="${id}"]`)!;
          const txt = inp.value.trim();
          const m = tab.marks.find((x) => x.id === id);
          if (!txt || !m) return;
          pushUndo(tab);
          m.replies = m.replies ?? [];
          m.replies.push({ author: "You", text: txt, at: new Date().toLocaleTimeString() });
          renderInspector();
          renderTabStrip();
        };
      });
    } else if (inspectorTab === "bookmarks") {
      inspBodyEl.innerHTML = `
        <div class="pc-insp-row">
          <button class="pc-btn pc-btn-primary" id="pc-add-bm">+ Bookmark Page ${tab.pageIndex + 1}</button>
        </div>
        <div class="pc-bm-list">
          ${
            tab.bookmarks.length
              ? tab.bookmarks
                  .map(
                    (b, idx) => `
                  <button class="pc-bm-row" data-bm-pg="${b.pageIndex}" style="padding-left:${10 + b.level * 12}px">
                    <span>${escapeHtml(b.title)}</span>
                    <span class="muted">p.${b.pageIndex + 1}</span>
                    ${b.custom ? `<span class="pc-bm-rm" data-bm-rm="${idx}">×</span>` : ""}
                  </button>
                `,
                  )
                  .join("")
              : `<div class="muted" style="padding:12px">No outline entries found. Add custom bookmarks above.</div>`
          }
        </div>
      `;
      inspBodyEl.querySelector<HTMLButtonElement>("#pc-add-bm")!.onclick = () => addCustomBookmark();
      inspBodyEl.querySelectorAll<HTMLElement>("[data-bm-pg]").forEach((b) => {
        b.onclick = (e) => {
          const rm = (e.target as HTMLElement).closest<HTMLElement>("[data-bm-rm]");
          if (rm) {
            tab.bookmarks.splice(Number(rm.dataset.bmRm), 1);
            renderInspector();
            return;
          }
          tab.pageIndex = Math.min(tab.pdfDoc.getPageCount() - 1, Math.max(0, Number(b.dataset.bmPg)));
          void renderWorkspace();
        };
      });
    } else if (inspectorTab === "meta") {
      const title = tab.pdfDoc.getTitle() ?? "";
      const author = tab.pdfDoc.getAuthor() ?? "";
      const subject = tab.pdfDoc.getSubject() ?? "";
      const keywords = tab.pdfDoc.getKeywords() ?? "";
      inspBodyEl.innerHTML = `
        <div class="pc-meta-form">
          <label>Title<input class="pc-input-sm" id="pc-m-title" value="${escapeHtml(title)}" /></label>
          <label>Author<input class="pc-input-sm" id="pc-m-author" value="${escapeHtml(author)}" /></label>
          <label>Subject<input class="pc-input-sm" id="pc-m-subj" value="${escapeHtml(subject)}" /></label>
          <label>Keywords<input class="pc-input-sm" id="pc-m-kw" value="${escapeHtml(keywords)}" /></label>
          <button class="pc-btn pc-btn-primary" id="pc-m-apply">Update Metadata</button>
          <button class="pc-btn pc-btn-subtle" id="pc-m-strip">Strip All Metadata</button>
        </div>
      `;
      inspBodyEl.querySelector<HTMLButtonElement>("#pc-m-apply")!.onclick = async () => {
        tab.pdfDoc.setTitle(inspBodyEl.querySelector<HTMLInputElement>("#pc-m-title")!.value);
        tab.pdfDoc.setAuthor(inspBodyEl.querySelector<HTMLInputElement>("#pc-m-author")!.value);
        tab.pdfDoc.setSubject(inspBodyEl.querySelector<HTMLInputElement>("#pc-m-subj")!.value);
        const kw = inspBodyEl.querySelector<HTMLInputElement>("#pc-m-kw")!.value;
        tab.pdfDoc.setKeywords(kw ? kw.split(",").map((s) => s.trim()) : []);
        tab.dirty = true;
        renderTabStrip();
        showToast("Metadata updated");
      };
      inspBodyEl.querySelector<HTMLButtonElement>("#pc-m-strip")!.onclick = () => void runCommandAction("strip-meta");
    } else {
      inspBodyEl.innerHTML = `
        <div class="pc-meta-form">
          <div style="font-size:12px" class="muted">Export or optimize <strong>${escapeHtml(tab.fileName)}</strong></div>
          <button class="pc-btn pc-btn-primary" id="pc-ex-png">Export Current Page as PNG</button>
          <button class="pc-btn pc-btn-subtle" id="pc-ex-jpg">Export Current Page as JPG</button>
          <button class="pc-btn pc-btn-subtle" id="pc-ex-txt">Extract All Text (.txt)</button>
          <button class="pc-btn pc-btn-subtle" id="pc-ex-cmp">Compress PDF (Balanced)</button>
        </div>
      `;
      inspBodyEl.querySelector<HTMLButtonElement>("#pc-ex-png")!.onclick = () => void exportCurrentPageImage("png");
      inspBodyEl.querySelector<HTMLButtonElement>("#pc-ex-jpg")!.onclick = () => void exportCurrentPageImage("jpg");
      inspBodyEl.querySelector<HTMLButtonElement>("#pc-ex-txt")!.onclick = () => void exportAllText();
      inspBodyEl.querySelector<HTMLButtonElement>("#pc-ex-cmp")!.onclick = () => void runCommandAction("compress-pdf");
    }
  }

  async function renderWorkspace() {
    const tab = activeTab();
    if (!tab) {
      emptyEl.style.display = "flex";
      paperWrap.style.display = "none";
      orgGridEl.style.display = "none";
      pgLabelEl.textContent = "0 / 0";
      return;
    }
    emptyEl.style.display = "none";

    const pageCount = tab.pdfDoc.getPageCount();
    if (tab.pageIndex >= pageCount) tab.pageIndex = Math.max(0, pageCount - 1);
    pgLabelEl.textContent = `${tab.pageIndex + 1} / ${pageCount}`;

    if (mode === "organize") {
      paperWrap.style.display = "none";
      orgGridEl.style.display = "grid";
      renderOrganizeGrid(tab);
      renderSubtools();
      renderLeftDrawer();
      return;
    }

    orgGridEl.style.display = "none";
    paperWrap.style.display = "inline-block";

    const page = await tab.pdfJsDoc.getPage(tab.pageIndex + 1);
    if (tab.fitMode === "fit-width") {
      const vp1 = page.getViewport({ scale: 1 });
      const availW = Math.max(320, viewportEl.clientWidth - 64);
      tab.zoom = Math.min(3.5, Math.max(0.35, availW / vp1.width));
    } else if (tab.fitMode === "fit-page") {
      const vp1 = page.getViewport({ scale: 1 });
      const availW = Math.max(320, viewportEl.clientWidth - 64);
      const availH = Math.max(320, viewportEl.clientHeight - 80);
      tab.zoom = Math.min(3.5, Math.max(0.35, Math.min(availW / vp1.width, availH / vp1.height)));
    }
    zoomLabelEl.textContent = `${Math.round(tab.zoom * 100)}%`;

    const vp = page.getViewport({ scale: tab.zoom });
    const dpr = Math.min(window.devicePixelRatio || 1, 2.5);
    canvasEl.width = Math.round(vp.width * dpr);
    canvasEl.height = Math.round(vp.height * dpr);
    canvasEl.style.width = `${Math.round(vp.width)}px`;
    canvasEl.style.height = `${Math.round(vp.height)}px`;
    paperWrap.style.width = `${Math.round(vp.width)}px`;
    paperWrap.style.height = `${Math.round(vp.height)}px`;
    overlayEl.setAttribute("viewBox", `0 0 ${vp.width} ${vp.height}`);

    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    await page.render({ canvasContext: ctx, viewport: vp }).promise;

    drawMarksOverlay();
    renderSubtools();
    renderLeftDrawer();
  }

  function renderOrganizeGrid(tab: PdfTabState) {
    const count = tab.pdfDoc.getPageCount();
    orgGridEl.innerHTML = Array.from({ length: count }, (_, i) => {
      const sel = tab.selectedPages.has(i);
      const thumbUrl = tab.thumbs.get(i);
      return `
        <div class="pc-org-card ${sel ? "is-selected" : ""}" data-org-pg="${i}">
          <div class="pc-org-check">${sel ? "✓" : ""}</div>
          <div class="pc-org-img">${thumbUrl ? `<img src="${thumbUrl}" />` : `<span>Page ${i + 1}</span>`}</div>
          <div class="pc-org-foot">
            <span>Page ${i + 1}</span>
            <div class="pc-org-btns">
              <button class="pc-pill-btn" data-mv-l="${i}" title="Move left" ${i === 0 ? "disabled" : ""}>‹</button>
              <button class="pc-pill-btn" data-mv-r="${i}" title="Move right" ${i === count - 1 ? "disabled" : ""}>›</button>
            </div>
          </div>
        </div>
      `;
    }).join("");

    orgGridEl.querySelectorAll<HTMLElement>("[data-org-pg]").forEach((card) => {
      const idx = Number(card.dataset.orgPg);
      card.onclick = (e) => {
        if ((e.target as HTMLElement).closest("button")) return;
        if ((e as MouseEvent).shiftKey || (e as MouseEvent).metaKey || (e as MouseEvent).ctrlKey) {
          if (tab.selectedPages.has(idx)) tab.selectedPages.delete(idx);
          else tab.selectedPages.add(idx);
        } else {
          tab.selectedPages = new Set([idx]);
          tab.pageIndex = idx;
        }
        renderOrganizeGrid(tab);
        renderSubtools();
      };
      card.ondblclick = () => {
        tab.pageIndex = idx;
        mode = "read";
        updateModePills();
        void renderWorkspace();
      };
    });

    orgGridEl.querySelectorAll<HTMLButtonElement>("[data-mv-l]").forEach((b) => {
      b.onclick = () => void swapPages(tab, Number(b.dataset.mvL), -1);
    });
    orgGridEl.querySelectorAll<HTMLButtonElement>("[data-mv-r]").forEach((b) => {
      b.onclick = () => void swapPages(tab, Number(b.dataset.mvR), 1);
    });

    void hydrateThumbs(tab, () => {
      if (mode === "organize" && activeTab()?.id === tab.id) {
        renderOrganizeGrid(tab);
      }
    });
  }

  async function swapPages(tab: PdfTabState, index: number, delta: number) {
    const count = tab.pdfDoc.getPageCount();
    const target = index + delta;
    if (target < 0 || target >= count) return;
    const order = Array.from({ length: count }, (_, i) => i);
    [order[index], order[target]] = [order[target], order[index]];
    const rebuilt = await PDFDocument.create();
    const copied = await rebuilt.copyPages(tab.pdfDoc, order);
    for (const p of copied) rebuilt.addPage(p);
    tab.pdfDoc = rebuilt;
    tab.marks.forEach((m) => {
      if (m.pageIndex === index) m.pageIndex = target;
      else if (m.pageIndex === target) m.pageIndex = index;
    });
    tab.pageIndex = target;
    tab.selectedPages = new Set([target]);
    await rebuildTabDocument(tab);
    showToast(`Moved page ${index + 1} to ${target + 1}`);
  }

  function drawMarksOverlay(draftMark?: PdfMark | null) {
    const tab = activeTab();
    if (!tab) {
      overlayEl.innerHTML = "";
      return;
    }
    const W = overlayEl.clientWidth || parseFloat(canvasEl.style.width) || 600;
    const H = overlayEl.clientHeight || parseFloat(canvasEl.style.height) || 800;

    const list = [...tab.marks.filter((m) => m.pageIndex === tab.pageIndex)];
    if (draftMark) list.push(draftMark);

    const parts: string[] = [
      `<defs><marker id="pc-arrow-head" markerWidth="10" markerHeight="10" refX="7" refY="3.5" orient="auto"><polygon points="0 0, 8 3.5, 0 7" fill="context-stroke"/></marker></defs>`,
    ];

    for (const m of list) {
      const px = m.x * W;
      const py = m.y * H;
      const pw = Math.max(8, m.w * W);
      const ph = Math.max(8, m.h * H);
      const sel = m.id === tab.selectedMarkId;

      if (m.kind === "highlight") {
        parts.push(`<rect x="${px}" y="${py}" width="${pw}" height="${ph}" rx="3" fill="${m.color}" fill-opacity="0.34" data-mid="${m.id}" />`);
      } else if (m.kind === "underline") {
        parts.push(`<line x1="${px}" y1="${py + ph}" x2="${px + pw}" y2="${py + ph}" stroke="${m.color}" stroke-width="${Math.max(2, m.thickness)}" data-mid="${m.id}" />`);
      } else if (m.kind === "strikeout") {
        parts.push(`<line x1="${px}" y1="${py + ph / 2}" x2="${px + pw}" y2="${py + ph / 2}" stroke="${m.color}" stroke-width="${Math.max(2, m.thickness)}" data-mid="${m.id}" />`);
      } else if (m.kind === "box") {
        parts.push(`<rect x="${px}" y="${py}" width="${pw}" height="${ph}" fill="none" stroke="${m.color}" stroke-width="${m.thickness}" data-mid="${m.id}" />`);
      } else if (m.kind === "oval") {
        parts.push(`<ellipse cx="${px + pw / 2}" cy="${py + ph / 2}" rx="${pw / 2}" ry="${ph / 2}" fill="none" stroke="${m.color}" stroke-width="${m.thickness}" data-mid="${m.id}" />`);
      } else if (m.kind === "line" || m.kind === "arrow") {
        const pts = m.points ?? [{ x: m.x, y: m.y }, { x: m.x + m.w, y: m.y + m.h }];
        const x1 = pts[0].x * W;
        const y1 = pts[0].y * H;
        const x2 = pts[pts.length - 1].x * W;
        const y2 = pts[pts.length - 1].y * H;
        parts.push(
          `<line x1="${x1}" y1="${y1}" x2="${x2}" y2="${y2}" stroke="${m.color}" stroke-width="${m.thickness}" stroke-linecap="round" ${m.kind === "arrow" ? 'marker-end="url(#pc-arrow-head)"' : ""} data-mid="${m.id}" />`,
        );
      } else if (m.kind === "whiteout") {
        parts.push(`<rect x="${px}" y="${py}" width="${pw}" height="${ph}" fill="#FFFFFF" stroke="#E5E7EB" stroke-dasharray="3 3" stroke-width="1" data-mid="${m.id}" />`);
      } else if (m.kind === "redact") {
        parts.push(`<rect x="${px}" y="${py}" width="${pw}" height="${ph}" fill="#090A0D" fill-opacity="0.86" stroke="#F23A62" stroke-width="1.5" stroke-dasharray="4 3" data-mid="${m.id}" />`);
        parts.push(`<text x="${px + 6}" y="${py + 14}" fill="#F23A62" font-size="10" font-weight="700" data-mid="${m.id}">REDACT</text>`);
      } else if (m.kind === "draw" && m.points && m.points.length > 1) {
        const d = m.points.map((p, i) => `${i === 0 ? "M" : "L"}${p.x * W},${p.y * H}`).join(" ");
        parts.push(`<path d="${d}" fill="none" stroke="${m.color}" stroke-width="${m.thickness}" stroke-linecap="round" stroke-linejoin="round" data-mid="${m.id}" />`);
      } else if ((m.kind === "text" || m.kind === "date") && m.text) {
        const fs = (m.fontSize ?? fontSize) * tab.zoom;
        parts.push(`<text x="${px}" y="${py + fs}" fill="${m.color}" font-size="${fs}" font-weight="600" data-mid="${m.id}">${escapeHtml(m.text)}</text>`);
      } else if (m.kind === "check") {
        parts.push(`<text x="${px}" y="${py + 22 * tab.zoom}" fill="${m.color}" font-size="${24 * tab.zoom}" font-weight="700" data-mid="${m.id}">✓</text>`);
      } else if (m.kind === "note") {
        parts.push(`<g data-mid="${m.id}"><rect x="${px}" y="${py}" width="26" height="26" rx="6" fill="#FFCC00" stroke="#92400E" stroke-width="1.4" /><text x="${px + 6}" y="${py + 18}" font-size="14">💬</text></g>`);
      } else if (m.kind === "stamp") {
        parts.push(`<g data-mid="${m.id}"><rect x="${px}" y="${py}" width="${pw}" height="${ph}" rx="5" fill="none" stroke="${m.color}" stroke-width="2.5" /><text x="${px + pw / 2}" y="${py + ph / 2 + 5}" text-anchor="middle" fill="${m.color}" font-size="${13 * tab.zoom}" font-weight="800" letter-spacing="1.2">${escapeHtml(m.text ?? activeStamp)}</text></g>`);
      } else if (m.kind === "sign" && m.sigDataUrl) {
        parts.push(`<image href="${m.sigDataUrl}" x="${px}" y="${py}" width="${pw}" height="${ph}" preserveAspectRatio="none" data-mid="${m.id}" />`);
      }

      if (sel) {
        parts.push(`<rect x="${px - 3}" y="${py - 3}" width="${pw + 6}" height="${ph + 6}" fill="none" stroke="#2D81FF" stroke-width="1.5" stroke-dasharray="4 3" pointer-events="none" />`);
        parts.push(`<rect x="${px + pw - 2}" y="${py + ph - 2}" width="9" height="9" rx="2" fill="#2D81FF" stroke="#FFFFFF" stroke-width="1" data-resize-id="${m.id}" style="cursor:nwse-resize" />`);
      }
    }

    overlayEl.innerHTML = parts.join("");
  }

  // Interactive Pointer Engine on Overlay (Draw, Move, Resize, Crop, Erase)
  let dragState:
    | { kind: "none" }
    | { kind: "create"; mark: PdfMark; startX: number; startY: number }
    | { kind: "move"; markId: string; startX: number; startY: number; origX: number; origY: number }
    | { kind: "resize"; markId: string; startX: number; startY: number; origW: number; origH: number }
    | { kind: "pan"; startClientX: number; startClientY: number; origLeft: number; origTop: number }
    | { kind: "crop"; x: number; y: number; w: number; h: number; startX: number; startY: number } = { kind: "none" };

  function normPos(e: PointerEvent) {
    const r = overlayEl.getBoundingClientRect();
    return {
      x: Math.min(1, Math.max(0, (e.clientX - r.left) / Math.max(1, r.width))),
      y: Math.min(1, Math.max(0, (e.clientY - r.top) / Math.max(1, r.height))),
    };
  }

  overlayEl.addEventListener("pointerdown", async (e) => {
    const tab = activeTab();
    if (!tab) return;
    const targetEl = e.target as HTMLElement;
    const pos = normPos(e);

    if (tool === "hand" || e.button === 1) {
      dragState = {
        kind: "pan",
        startClientX: e.clientX,
        startClientY: e.clientY,
        origLeft: viewportEl.scrollLeft,
        origTop: viewportEl.scrollTop,
      };
      overlayEl.setPointerCapture(e.pointerId);
      overlayEl.style.cursor = "grabbing";
      return;
    }

    const resizeId = targetEl.getAttribute("data-resize-id");
    if (resizeId && tool === "select") {
      const m = tab.marks.find((x) => x.id === resizeId);
      if (m) {
        pushUndo(tab);
        dragState = { kind: "resize", markId: m.id, startX: pos.x, startY: pos.y, origW: m.w, origH: m.h };
        overlayEl.setPointerCapture(e.pointerId);
      }
      return;
    }

    const mid = targetEl.getAttribute("data-mid");
    if (tool === "erase") {
      if (mid) {
        pushUndo(tab);
        tab.marks = tab.marks.filter((m) => m.id !== mid);
        tab.selectedMarkId = null;
        drawMarksOverlay();
        renderInspector();
        renderTabStrip();
      }
      return;
    }

    if (tool === "select") {
      if (mid) {
        const m = tab.marks.find((x) => x.id === mid);
        tab.selectedMarkId = mid;
        if (m) {
          pushUndo(tab);
          dragState = { kind: "move", markId: mid, startX: pos.x, startY: pos.y, origX: m.x, origY: m.y };
          overlayEl.setPointerCapture(e.pointerId);
        }
      } else {
        tab.selectedMarkId = null;
      }
      drawMarksOverlay();
      renderInspector();
      return;
    }

    if (tool === "crop") {
      dragState = { kind: "crop", x: pos.x, y: pos.y, w: 0.01, h: 0.01, startX: pos.x, startY: pos.y };
      overlayEl.setPointerCapture(e.pointerId);
      return;
    }

    if (tool === "text" || tool === "note") {
      const msg = await promptModal(
        tool === "note" ? "Sticky Note" : "Add Text Annotation",
        tool === "note" ? "Write review comment…" : "Type text to place on page…",
      );
      if (!msg?.trim()) return;
      pushUndo(tab);
      const id = crypto.randomUUID();
      tab.marks.push({
        id,
        pageIndex: tab.pageIndex,
        kind: tool,
        x: pos.x,
        y: pos.y,
        w: tool === "note" ? 0.04 : Math.min(0.45, Math.max(0.14, msg.length * 0.013)),
        h: tool === "note" ? 0.04 : 0.045,
        color: tool === "note" ? "#FFCC00" : inkColor,
        thickness,
        fontSize,
        text: msg.trim(),
        status: "open",
      });
      tab.selectedMarkId = id;
      drawMarksOverlay();
      renderInspector();
      renderTabStrip();
      return;
    }

    if (tool === "check" || tool === "date") {
      pushUndo(tab);
      tab.marks.push({
        id: crypto.randomUUID(),
        pageIndex: tab.pageIndex,
        kind: tool,
        x: pos.x,
        y: pos.y,
        w: tool === "date" ? 0.16 : 0.04,
        h: 0.04,
        color: inkColor,
        thickness,
        fontSize,
        text: tool === "date" ? new Date().toLocaleDateString() : "✓",
      });
      drawMarksOverlay();
      renderTabStrip();
      return;
    }

    if (tool === "sign") {
      if (!signatures.length) {
        openSignatureModal();
        return;
      }
      const sigData = signatures[activeSigIdx] ?? signatures[0];
      pushUndo(tab);
      const id = crypto.randomUUID();
      tab.marks.push({
        id,
        pageIndex: tab.pageIndex,
        kind: "sign",
        x: Math.max(0.02, pos.x - 0.11),
        y: Math.max(0.02, pos.y - 0.04),
        w: 0.22,
        h: 0.08,
        color: inkColor,
        thickness,
        sigDataUrl: sigData,
      });
      tab.selectedMarkId = id;
      drawMarksOverlay();
      renderTabStrip();
      return;
    }

    if (tool === "stamp") {
      pushUndo(tab);
      const id = crypto.randomUUID();
      tab.marks.push({
        id,
        pageIndex: tab.pageIndex,
        kind: "stamp",
        x: Math.max(0.02, pos.x - 0.1),
        y: Math.max(0.02, pos.y - 0.025),
        w: 0.2,
        h: 0.052,
        color: inkColor,
        thickness,
        text: activeStamp,
        status: "open",
      });
      tab.selectedMarkId = id;
      drawMarksOverlay();
      renderInspector();
      renderTabStrip();
      return;
    }

    // Drag-created shapes / freehand / redaction / whiteout / highlight
    const mark: PdfMark = {
      id: crypto.randomUUID(),
      pageIndex: tab.pageIndex,
      kind: tool,
      x: pos.x,
      y: pos.y,
      w: 0.005,
      h: 0.005,
      color: tool === "redact" ? "#090A0D" : inkColor,
      thickness,
      points: tool === "draw" || tool === "line" || tool === "arrow" ? [pos] : undefined,
      status: "open",
    };
    dragState = { kind: "create", mark, startX: pos.x, startY: pos.y };
    overlayEl.setPointerCapture(e.pointerId);
  });

  overlayEl.addEventListener("pointermove", (e) => {
    if (dragState.kind === "none") return;
    const tab = activeTab();
    if (!tab) return;

    if (dragState.kind === "pan") {
      viewportEl.scrollLeft = dragState.origLeft - (e.clientX - dragState.startClientX);
      viewportEl.scrollTop = dragState.origTop - (e.clientY - dragState.startClientY);
      return;
    }

    const pos = normPos(e);
    if (dragState.kind === "move") {
      const ds = dragState;
      const m = tab.marks.find((x) => x.id === ds.markId);
      if (m) {
        const dx = pos.x - ds.startX;
        const dy = pos.y - ds.startY;
        const oldX = m.x;
        const oldY = m.y;
        m.x = Math.min(0.96, Math.max(0, ds.origX + dx));
        m.y = Math.min(0.96, Math.max(0, ds.origY + dy));
        if (m.points) {
          const sx = m.x - oldX;
          const sy = m.y - oldY;
          m.points = m.points.map((pt) => ({ x: pt.x + sx, y: pt.y + sy }));
        }
        drawMarksOverlay();
      }
      return;
    }

    if (dragState.kind === "resize") {
      const ds = dragState;
      const m = tab.marks.find((x) => x.id === ds.markId);
      if (m) {
        m.w = Math.max(0.02, Math.min(0.95 - m.x, ds.origW + (pos.x - ds.startX)));
        m.h = Math.max(0.015, Math.min(0.95 - m.y, ds.origH + (pos.y - ds.startY)));
        drawMarksOverlay();
      }
      return;
    }

    if (dragState.kind === "crop") {
      dragState.x = Math.min(dragState.startX, pos.x);
      dragState.y = Math.min(dragState.startY, pos.y);
      dragState.w = Math.abs(pos.x - dragState.startX);
      dragState.h = Math.abs(pos.y - dragState.startY);
      const W = overlayEl.clientWidth || 600;
      const H = overlayEl.clientHeight || 800;
      drawMarksOverlay();
      overlayEl.insertAdjacentHTML(
        "beforeend",
        `<rect x="${dragState.x * W}" y="${dragState.y * H}" width="${dragState.w * W}" height="${dragState.h * H}" fill="rgba(45,129,255,0.18)" stroke="#2D81FF" stroke-width="2" stroke-dasharray="5 3" />`,
      );
      return;
    }

    const m = dragState.mark;
    if (m.kind === "draw") {
      m.points!.push(pos);
      const xs = m.points!.map((p) => p.x);
      const ys = m.points!.map((p) => p.y);
      m.x = Math.min(...xs);
      m.y = Math.min(...ys);
      m.w = Math.max(0.01, Math.max(...xs) - m.x);
      m.h = Math.max(0.01, Math.max(...ys) - m.y);
    } else if (m.kind === "line" || m.kind === "arrow") {
      m.points = [{ x: dragState.startX, y: dragState.startY }, pos];
      m.x = Math.min(dragState.startX, pos.x);
      m.y = Math.min(dragState.startY, pos.y);
      m.w = Math.abs(pos.x - dragState.startX);
      m.h = Math.abs(pos.y - dragState.startY);
    } else {
      m.x = Math.min(dragState.startX, pos.x);
      m.y = Math.min(dragState.startY, pos.y);
      m.w = Math.abs(pos.x - dragState.startX);
      m.h = Math.abs(pos.y - dragState.startY);
    }
    drawMarksOverlay(m);
  });

  overlayEl.addEventListener("pointerup", async () => {
    const cur = dragState;
    dragState = { kind: "none" };
    updateCursor();
    const tab = activeTab();
    if (!tab) return;

    if (cur.kind === "create") {
      if (cur.mark.w > 0.008 || cur.mark.h > 0.008 || (cur.mark.points?.length ?? 0) > 2) {
        pushUndo(tab);
        tab.marks.push(cur.mark);
        tab.selectedMarkId = cur.mark.id;
        renderInspector();
        renderSubtools();
        renderTabStrip();
      }
      drawMarksOverlay();
    } else if (cur.kind === "crop") {
      if (cur.w > 0.08 && cur.h > 0.08) {
        const page = tab.pdfDoc.getPage(tab.pageIndex);
        const { x, y, width, height } = page.getCropBox();
        const nx = x + cur.x * width;
        const ny = y + (1 - cur.y - cur.h) * height;
        const nw = cur.w * width;
        const nh = cur.h * height;
        page.setCropBox(nx, ny, nw, nh);
        await rebuildTabDocument(tab);
        showToast("Cropped current page");
      }
      drawMarksOverlay();
    }
  });

  overlayEl.addEventListener("dblclick", async (e) => {
    const tab = activeTab();
    const mid = (e.target as HTMLElement).getAttribute("data-mid");
    if (!tab || !mid) return;
    const m = tab.marks.find((x) => x.id === mid);
    if (!m || (m.kind !== "text" && m.kind !== "note" && m.kind !== "stamp")) return;
    const next = await promptModal("Edit Annotation Text", "", m.text ?? "");
    if (next !== null && next.trim()) {
      pushUndo(tab);
      m.text = next.trim();
      drawMarksOverlay();
      renderInspector();
      renderTabStrip();
    }
  });

  // Trackpad Pinch-In & Pinch-Out Zoom (cross-platform ctrlKey wheel + WebKit gesturechange)
  let livePinchBaseScale = 1;
  function applyAnchoredZoom(nextZoom: number, clientX: number, clientY: number) {
    const tab = activeTab();
    if (!tab) return;
    tab.fitMode = "manual";
    const clamped = Math.min(4.2, Math.max(0.32, nextZoom));
    if (Math.abs(clamped - tab.zoom) < 0.002) return;

    const rect = viewportEl.getBoundingClientRect();
    const px = clientX - rect.left + viewportEl.scrollLeft;
    const py = clientY - rect.top + viewportEl.scrollTop;
    const ratio = clamped / tab.zoom;
    tab.zoom = clamped;
    zoomLabelEl.textContent = `${Math.round(tab.zoom * 100)}%`;

    livePinchBaseScale *= ratio;
    paperWrap.style.transformOrigin = "0 0";
    paperWrap.style.transform = `scale(${livePinchBaseScale})`;
    viewportEl.scrollLeft = Math.max(0, px * ratio - (clientX - rect.left));
    viewportEl.scrollTop = Math.max(0, py * ratio - (clientY - rect.top));

    if (zoomDebounceTimer) window.clearTimeout(zoomDebounceTimer);
    zoomDebounceTimer = window.setTimeout(() => {
      livePinchBaseScale = 1;
      paperWrap.style.transform = "";
      void renderWorkspace();
    }, 110);
  }

  viewportEl.addEventListener(
    "wheel",
    (e) => {
      if (!e.ctrlKey && !e.metaKey) return;
      e.preventDefault();
      const tab = activeTab();
      if (!tab) return;
      const factor = Math.exp(-e.deltaY * 0.011);
      applyAnchoredZoom(tab.zoom * factor, e.clientX, e.clientY);
    },
    { passive: false },
  );

  let gestureStartZoom = 1;
  viewportEl.addEventListener("gesturestart" as any, (e: any) => {
    e.preventDefault();
    gestureStartZoom = activeTab()?.zoom ?? 1;
  });
  viewportEl.addEventListener("gesturechange" as any, (e: any) => {
    e.preventDefault();
    const tab = activeTab();
    if (!tab) return;
    const r = viewportEl.getBoundingClientRect();
    applyAnchoredZoom(gestureStartZoom * (e.scale ?? 1), r.left + r.width / 2, r.top + r.height / 2);
  });

  // PDF Operations
  async function bakeMarksIntoDocument(doc: PDFDocument, marksToBurn: PdfMark[]) {
    if (!marksToBurn.length) return;
    const font: PDFFont = await doc.embedFont(StandardFonts.Helvetica);
    const boldFont: PDFFont = await doc.embedFont(StandardFonts.HelveticaBold);
    const pages = doc.getPages();

    for (const m of marksToBurn) {
      const page = pages[m.pageIndex];
      if (!page) continue;
      const { width, height } = page.getSize();
      const [cr, cg, cb] = hexToRgbNorm(m.color);
      const col = rgb(cr, cg, cb);

      if (m.kind === "highlight") {
        page.drawRectangle({
          x: m.x * width,
          y: height - (m.y + m.h) * height,
          width: m.w * width,
          height: m.h * height,
          color: col,
          opacity: 0.34,
        });
      } else if (m.kind === "underline") {
        const y = height - (m.y + m.h) * height;
        page.drawLine({
          start: { x: m.x * width, y },
          end: { x: (m.x + m.w) * width, y },
          color: col,
          thickness: Math.max(1.5, m.thickness),
        });
      } else if (m.kind === "strikeout") {
        const y = height - (m.y + m.h / 2) * height;
        page.drawLine({
          start: { x: m.x * width, y },
          end: { x: (m.x + m.w) * width, y },
          color: col,
          thickness: Math.max(1.5, m.thickness),
        });
      } else if (m.kind === "box") {
        page.drawRectangle({
          x: m.x * width,
          y: height - (m.y + m.h) * height,
          width: m.w * width,
          height: m.h * height,
          borderColor: col,
          borderWidth: m.thickness,
        });
      } else if (m.kind === "oval") {
        page.drawEllipse({
          x: (m.x + m.w / 2) * width,
          y: height - (m.y + m.h / 2) * height,
          xScale: (m.w * width) / 2,
          yScale: (m.h * height) / 2,
          borderColor: col,
          borderWidth: m.thickness,
        });
      } else if (m.kind === "line" || m.kind === "arrow") {
        const pts = m.points ?? [{ x: m.x, y: m.y }, { x: m.x + m.w, y: m.y + m.h }];
        const x1 = pts[0].x * width;
        const y1 = height - pts[0].y * height;
        const x2 = pts[pts.length - 1].x * width;
        const y2 = height - pts[pts.length - 1].y * height;
        page.drawLine({ start: { x: x1, y: y1 }, end: { x: x2, y: y2 }, color: col, thickness: m.thickness });
        if (m.kind === "arrow") {
          const ang = Math.atan2(y2 - y1, x2 - x1);
          const head = 8 + m.thickness;
          page.drawLine({
            start: { x: x2, y: y2 },
            end: { x: x2 - head * Math.cos(ang - 0.45), y: y2 - head * Math.sin(ang - 0.45) },
            color: col,
            thickness: m.thickness,
          });
          page.drawLine({
            start: { x: x2, y: y2 },
            end: { x: x2 - head * Math.cos(ang + 0.45), y: y2 - head * Math.sin(ang + 0.45) },
            color: col,
            thickness: m.thickness,
          });
        }
      } else if (m.kind === "whiteout") {
        page.drawRectangle({
          x: m.x * width,
          y: height - (m.y + m.h) * height,
          width: m.w * width,
          height: m.h * height,
          color: rgb(1, 1, 1),
        });
      } else if (m.kind === "redact") {
        page.drawRectangle({
          x: m.x * width,
          y: height - (m.y + m.h) * height,
          width: m.w * width,
          height: m.h * height,
          color: rgb(0, 0, 0),
        });
      } else if (m.kind === "draw" && m.points && m.points.length > 1) {
        for (let i = 1; i < m.points.length; i++) {
          page.drawLine({
            start: { x: m.points[i - 1].x * width, y: height - m.points[i - 1].y * height },
            end: { x: m.points[i].x * width, y: height - m.points[i].y * height },
            color: col,
            thickness: m.thickness,
          });
        }
      } else if ((m.kind === "text" || m.kind === "date") && m.text) {
        const fs = m.fontSize ?? fontSize;
        page.drawText(m.text, {
          x: m.x * width,
          y: height - m.y * height - fs,
          size: fs,
          font,
          color: col,
        });
      } else if (m.kind === "note" && m.text) {
        page.drawRectangle({
          x: m.x * width,
          y: height - (m.y + 0.04) * height,
          width: Math.max(110, Math.min(240, m.text.length * 6.5)),
          height: 22,
          color: rgb(1, 0.94, 0.58),
          borderColor: rgb(0.65, 0.48, 0.06),
          borderWidth: 1,
        });
        page.drawText(m.text.slice(0, 48), {
          x: m.x * width + 6,
          y: height - (m.y + 0.04) * height + 7,
          size: 9.5,
          font,
          color: rgb(0.15, 0.12, 0.03),
        });
      } else if (m.kind === "check") {
        page.drawText("✓", {
          x: m.x * width,
          y: height - m.y * height - 18,
          size: 18,
          font: boldFont,
          color: col,
        });
      } else if (m.kind === "stamp") {
        const lbl = m.text ?? "APPROVED";
        const bx = m.x * width;
        const by = height - (m.y + m.h) * height;
        const bw = m.w * width;
        const bh = m.h * height;
        page.drawRectangle({ x: bx, y: by, width: bw, height: bh, borderColor: col, borderWidth: 2 });
        page.drawText(lbl, { x: bx + 10, y: by + bh / 2 - 5, size: 12, font: boldFont, color: col });
      } else if (m.kind === "sign" && m.sigDataUrl) {
        const pngBytes = Uint8Array.from(atob(m.sigDataUrl.split(",")[1]), (c) => c.charCodeAt(0));
        const img = await doc.embedPng(pngBytes);
        page.drawImage(img, {
          x: m.x * width,
          y: height - (m.y + m.h) * height,
          width: m.w * width,
          height: m.h * height,
        });
      }
    }
  }

  async function applyPermanentRedactions(tab: PdfTabState) {
    const redMarks = tab.marks.filter((m) => m.kind === "redact");
    if (!redMarks.length) return;
    if (!window.confirm(`Permanently flatten and destroy redacted regions on ${new Set(redMarks.map((m) => m.pageIndex)).size} page(s)? This removes underlying text on those pages.`)) {
      return;
    }

    const pagesAffected = new Set(redMarks.map((m) => m.pageIndex));
    const workingBytes = await tab.pdfDoc.save();
    const freshDoc = await PDFDocument.load(workingBytes, { ignoreEncryption: true });
    const freshJs = await pdfjsLib.getDocument({ data: workingBytes.slice() }).promise;

    for (const pIdx of pagesAffected) {
      const pdfPage = freshDoc.getPage(pIdx);
      const { width, height } = pdfPage.getSize();
      const jsPage = await freshJs.getPage(pIdx + 1);
      const vp = jsPage.getViewport({ scale: 2.5 });
      const rc = document.createElement("canvas");
      rc.width = Math.round(vp.width);
      rc.height = Math.round(vp.height);
      const rctx = rc.getContext("2d")!;
      await jsPage.render({ canvasContext: rctx, viewport: vp }).promise;

      rctx.fillStyle = "#000000";
      for (const m of redMarks.filter((x) => x.pageIndex === pIdx)) {
        rctx.fillRect(m.x * rc.width, m.y * rc.height, m.w * rc.width, m.h * rc.height);
      }

      const jpgDataUrl = rc.toDataURL("image/jpeg", 0.92);
      const jpgBytes = Uint8Array.from(atob(jpgDataUrl.split(",")[1]), (c) => c.charCodeAt(0));
      const embedded = await freshDoc.embedJpg(jpgBytes);
      const idxBefore = pIdx;
      freshDoc.removePage(idxBefore);
      const blank = freshDoc.insertPage(idxBefore, [width, height]);
      blank.drawImage(embedded, { x: 0, y: 0, width, height });
    }

    tab.pdfDoc = freshDoc;
    tab.marks = tab.marks.filter((m) => m.kind !== "redact");
    tab.undoStack = [];
    tab.redoStack = [];
    await rebuildTabDocument(tab);
    showToast("Redactions permanently applied");
  }

  async function addHeaderFooterBates(tab: PdfTabState) {
    const template = await promptModal(
      "Header / Footer / Bates Numbering",
      "Text ({n} = page #, {total} = total, {bates} = 000001)",
      "Confidential — Page {n} of {total}",
    );
    if (!template?.trim()) return;
    const font = await tab.pdfDoc.embedFont(StandardFonts.Helvetica);
    const pages = tab.pdfDoc.getPages();
    const total = pages.length;
    pages.forEach((p, idx) => {
      const { width } = p.getSize();
      const bates = String(idx + 1).padStart(6, "0");
      const text = template
        .replace(/\{n\}/gi, String(idx + 1))
        .replace(/\{total\}/gi, String(total))
        .replace(/\{bates\}/gi, bates);
      p.drawText(text, {
        x: Math.max(28, width / 2 - text.length * 2.6),
        y: 18,
        size: 9.5,
        font,
        color: rgb(0.32, 0.34, 0.38),
      });
    });
    await rebuildTabDocument(tab);
    showToast("Added Bates / Footer to all pages");
  }

  async function applyWatermarkToPdf(tab: PdfTabState) {
    const text = await promptModal("PDF Watermark", "Watermark text", "CONFIDENTIAL");
    if (!text?.trim()) return;
    const font = await tab.pdfDoc.embedFont(StandardFonts.HelveticaBold);
    for (const p of tab.pdfDoc.getPages()) {
      const { width, height } = p.getSize();
      const sz = Math.max(28, Math.min(68, width * 0.085));
      p.drawText(text.trim(), {
        x: width * 0.16,
        y: height * 0.42,
        size: sz,
        font,
        color: rgb(0.86, 0.18, 0.28),
        opacity: 0.22,
        rotate: degrees(34),
      });
    }
    await rebuildTabDocument(tab);
    showToast("Applied diagonal watermark");
  }

  async function insertPdfPages(tab: PdfTabState) {
    const chosen = await open({
      multiple: true,
      filters: [{ name: "PDF", extensions: ["pdf"] }],
    });
    const list = Array.isArray(chosen) ? chosen : chosen ? [chosen] : [];
    if (!list.length) return;
    let added = 0;
    for (const path of list) {
      const b64 = await invoke<string>("read_file_base64", { path });
      const src = await PDFDocument.load(base64ToUint8(b64), { ignoreEncryption: true });
      const indices = src.getPageIndices();
      const copied = await tab.pdfDoc.copyPages(src, indices);
      for (const p of copied) {
        tab.pdfDoc.addPage(p);
        added++;
      }
    }
    await rebuildTabDocument(tab);
    showToast(`Inserted ${added} page(s)`);
  }

  async function extractSelectedPages(tab: PdfTabState) {
    const sel = Array.from(tab.selectedPages).sort((a, b) => a - b);
    if (!sel.length) return;
    const outDoc = await PDFDocument.create();
    const copied = await outDoc.copyPages(tab.pdfDoc, sel);
    for (const p of copied) outDoc.addPage(p);
    const outBytes = await outDoc.save();
    const outPath = await invoke<string>("save_binary_output", {
      sourcePath: tab.filePath,
      dataBase64: uint8ToBase64(outBytes),
      toDownloads,
      suffix: `extract-${sel.length}p`,
      ext: "pdf",
      targetTag: "pdf-pages",
    });
    showToast(`Extracted ${sel.length}p -> ${outPath.split(/[\\/]/).pop()}`);
  }

  async function exportCurrentPageImage(ext: "png" | "jpg") {
    const tab = activeTab();
    if (!tab) return;
    const page = await tab.pdfJsDoc.getPage(tab.pageIndex + 1);
    const vp = page.getViewport({ scale: 2.5 });
    const ec = document.createElement("canvas");
    ec.width = Math.round(vp.width);
    ec.height = Math.round(vp.height);
    const ectx = ec.getContext("2d")!;
    if (ext === "jpg") {
      ectx.fillStyle = "#FFFFFF";
      ectx.fillRect(0, 0, ec.width, ec.height);
    }
    await page.render({ canvasContext: ectx, viewport: vp }).promise;
    const dataUrl = ec.toDataURL(ext === "png" ? "image/png" : "image/jpeg", 0.94);
    const b64 = dataUrl.split(",")[1];
    const outPath = await invoke<string>("save_binary_output", {
      sourcePath: tab.filePath,
      dataBase64: b64,
      toDownloads,
      suffix: `page-${tab.pageIndex + 1}`,
      ext,
      targetTag: `pdf-export-${ext}`,
    });
    showToast(`Saved ${outPath.split(/[\\/]/).pop()}`);
  }

  async function exportAllText() {
    const tab = activeTab();
    if (!tab) return;
    const chunks: string[] = [];
    for (let i = 1; i <= tab.pdfJsDoc.numPages; i++) {
      const p = await tab.pdfJsDoc.getPage(i);
      const tc = await p.getTextContent();
      const line = tc.items.map((it: any) => ("str" in it ? it.str : "")).join(" ");
      chunks.push(`--- Page ${i} ---\n${line}`);
    }
    const outPath = await invoke<string>("save_text_output", {
      sourcePath: tab.filePath,
      text: chunks.join("\n\n"),
      suffix: "extracted",
      ext: "txt",
      targetTag: "pdf-txt",
    });
    showToast(`Saved ${outPath.split(/[\\/]/).pop()}`);
  }

  function addCustomBookmark() {
    const tab = activeTab();
    if (!tab) return;
    tab.bookmarks.unshift({
      title: `Bookmark (Page ${tab.pageIndex + 1})`,
      pageIndex: tab.pageIndex,
      level: 0,
      custom: true,
    });
    showRightInspector = true;
    inspectorTab = "bookmarks";
    renderInspector();
    showToast(`Bookmarked page ${tab.pageIndex + 1}`);
  }

  async function saveTab(overwrite: boolean) {
    const tab = activeTab();
    if (!tab) return;
    const clone = await PDFDocument.load(await tab.pdfDoc.save(), { ignoreEncryption: true });
    await bakeMarksIntoDocument(clone, tab.marks);
    const outBytes = await clone.save({ useObjectStreams: true });
    const b64 = uint8ToBase64(outBytes);
    if (overwrite) {
      if (!window.confirm(`Overwrite original file "${tab.fileName}"?`)) return;
      const outPath = await invoke<string>("overwrite_binary_file", {
        targetPath: tab.filePath,
        dataBase64: b64,
        targetTag: "pdf-edit",
      });
      tab.bytes = outBytes;
      tab.pdfDoc = await PDFDocument.load(outBytes, { ignoreEncryption: true });
      tab.pdfJsDoc = await pdfjsLib.getDocument({ data: outBytes.slice() }).promise;
      tab.marks = [];
      tab.undoStack = [];
      tab.redoStack = [];
      tab.dirty = false;
      renderTabStrip();
      await renderWorkspace();
      showToast(`Overwrote ${tab.fileName}`);
      onSaved(outPath);
    } else {
      const outPath = await invoke<string>("save_binary_output", {
        sourcePath: tab.filePath,
        dataBase64: b64,
        toDownloads,
        suffix: "edited",
        ext: "pdf",
        targetTag: "pdf-edit",
      });
      tab.dirty = false;
      renderTabStrip();
      onSaved(outPath);
    }
  }

  async function runTextSearch(query: string) {
    const tab = activeTab();
    searchQuery = query.trim();
    searchMatches = [];
    searchCursor = 0;
    const countEl = container.querySelector<HTMLElement>("#pc-search-count");
    if (!tab || !searchQuery) {
      if (countEl) countEl.textContent = "0 matches";
      return;
    }
    const lower = searchQuery.toLowerCase();
    for (let i = 1; i <= tab.pdfJsDoc.numPages; i++) {
      const pg = await tab.pdfJsDoc.getPage(i);
      const tc = await pg.getTextContent();
      const text = tc.items.map((it: any) => ("str" in it ? it.str : "")).join(" ");
      if (text.toLowerCase().includes(lower)) {
        searchMatches.push({ pageIndex: i - 1, snippet: text.slice(0, 80) });
      }
    }
    if (countEl) countEl.textContent = `${searchMatches.length} page(s)`;
    if (searchMatches.length) {
      tab.pageIndex = searchMatches[0].pageIndex;
      await renderWorkspace();
    }
  }

  async function promptModal(title: string, placeholder: string, defaultVal = ""): Promise<string | null> {
    return new Promise((resolve) => {
      const ov = document.createElement("div");
      ov.className = "modal-backdrop";
      ov.innerHTML = `
        <div class="modal-card">
          <div style="font-weight:700;font-size:13.5px">${escapeHtml(title)}</div>
          <input id="pcm-in" class="input-field" placeholder="${escapeHtml(placeholder)}" value="${escapeHtml(defaultVal)}" />
          <div style="display:flex;gap:8px;justify-content:flex-end">
            <button class="btn" id="pcm-cancel">Cancel</button>
            <button class="btn btn-primary" id="pcm-ok">Apply</button>
          </div>
        </div>
      `;
      document.body.appendChild(ov);
      const inp = ov.querySelector<HTMLInputElement>("#pcm-in")!;
      inp.focus();
      inp.select();
      const finish = (v: string | null) => { ov.remove(); resolve(v); };
      ov.querySelector<HTMLButtonElement>("#pcm-cancel")!.onclick = () => finish(null);
      ov.querySelector<HTMLButtonElement>("#pcm-ok")!.onclick = () => finish(inp.value);
      inp.onkeydown = (e) => {
        if (e.key === "Enter") finish(inp.value);
        if (e.key === "Escape") finish(null);
      };
    });
  }

  function openSignatureModal() {
    const ov = document.createElement("div");
    ov.className = "modal-backdrop";
    ov.innerHTML = `
      <div class="modal-card" style="width:420px;max-width:92vw">
        <div style="display:flex;align-items:center;justify-content:space-between">
          <strong style="font-size:14px">Signature Vault</strong>
          <button class="pc-icon-btn" id="sig-close">✕</button>
        </div>
        ${
          signatures.length
            ? `<div class="pc-sig-saved">${signatures
                .map(
                  (s, i) => `
                  <div class="pc-sig-chip ${i === activeSigIdx ? "is-active" : ""}" data-sidx="${i}">
                    <img src="${s}" />
                    <button class="pc-tab-x" data-sdel="${i}">×</button>
                  </div>
                `,
                )
                .join("")}</div>`
            : `<div class="muted" style="font-size:11.5px">Draw, type, or upload a signature below.</div>`
        }
        <canvas id="sig-pad" width="380" height="126" style="background:#FFFFFF;border-radius:10px;border:1px solid #D4D4D8;cursor:crosshair"></canvas>
        <div style="display:flex;gap:8px;align-items:center">
          <input id="sig-type" class="input-field" style="flex:1" placeholder="Or type name to render cursive signature…" />
          <button class="btn" id="sig-type-btn">Render</button>
        </div>
        <div style="display:flex;gap:8px;justify-content:space-between">
          <div style="display:flex;gap:6px">
            <button class="btn" id="sig-clear">Clear</button>
            <button class="btn" id="sig-upload">Upload PNG</button>
          </div>
          <button class="btn btn-primary" id="sig-save">Save & Place</button>
        </div>
      </div>
    `;
    document.body.appendChild(ov);
    const pad = ov.querySelector<HTMLCanvasElement>("#sig-pad")!;
    const sctx = pad.getContext("2d")!;
    let drawing = false;
    let hasInk = false;

    const pt = (e: PointerEvent) => {
      const r = pad.getBoundingClientRect();
      return { x: ((e.clientX - r.left) / r.width) * pad.width, y: ((e.clientY - r.top) / r.height) * pad.height };
    };
    pad.onpointerdown = (e) => {
      drawing = true;
      hasInk = true;
      const p = pt(e);
      sctx.beginPath();
      sctx.moveTo(p.x, p.y);
      sctx.strokeStyle = "#111827";
      sctx.lineWidth = 3;
      sctx.lineCap = "round";
      sctx.lineJoin = "round";
    };
    pad.onpointermove = (e) => {
      if (!drawing) return;
      const p = pt(e);
      sctx.lineTo(p.x, p.y);
      sctx.stroke();
    };
    pad.onpointerup = () => { drawing = false; };

    ov.querySelector<HTMLButtonElement>("#sig-clear")!.onclick = () => {
      sctx.clearRect(0, 0, pad.width, pad.height);
      hasInk = false;
    };
    ov.querySelector<HTMLButtonElement>("#sig-type-btn")!.onclick = () => {
      const txt = ov.querySelector<HTMLInputElement>("#sig-type")!.value.trim();
      if (!txt) return;
      sctx.clearRect(0, 0, pad.width, pad.height);
      sctx.fillStyle = "#111827";
      sctx.font = 'italic 44px "Brush Script MT", "Apple Chancery", Georgia, serif';
      sctx.textAlign = "center";
      sctx.textBaseline = "middle";
      sctx.fillText(txt, pad.width / 2, pad.height / 2);
      hasInk = true;
    };
    ov.querySelector<HTMLButtonElement>("#sig-upload")!.onclick = () => {
      const inp = document.createElement("input");
      inp.type = "file";
      inp.accept = "image/png,image/jpeg";
      inp.onchange = () => {
        const f = inp.files?.[0];
        if (!f) return;
        const reader = new FileReader();
        reader.onload = () => {
          const url = String(reader.result);
          signatures.unshift(url);
          saveSignatureVault(signatures);
          activeSigIdx = 0;
          ov.remove();
          selectTool("sign");
          showToast("Signature saved & ready to place");
        };
        reader.readAsDataURL(f);
      };
      inp.click();
    };
    ov.querySelectorAll<HTMLElement>("[data-sidx]").forEach((el) => {
      el.onclick = (e) => {
        const del = (e.target as HTMLElement).closest<HTMLElement>("[data-sdel]");
        if (del) {
          signatures.splice(Number(del.dataset.sdel), 1);
          saveSignatureVault(signatures);
          ov.remove();
          openSignatureModal();
          return;
        }
        activeSigIdx = Number(el.dataset.sidx);
        ov.remove();
        selectTool("sign");
      };
    });
    ov.querySelector<HTMLButtonElement>("#sig-save")!.onclick = () => {
      if (hasInk) {
        signatures.unshift(pad.toDataURL("image/png"));
        saveSignatureVault(signatures);
        activeSigIdx = 0;
      }
      ov.remove();
      if (signatures.length) {
        selectTool("sign");
        showToast("Click anywhere on page to place signature");
      }
    };
    ov.querySelector<HTMLButtonElement>("#sig-close")!.onclick = () => ov.remove();
  }

  function openCommandPalette() {
    if (showCmdPalette) return;
    showCmdPalette = true;
    const cmds = [
      { label: "Rotate Page Right 90°", act: "rot-r" },
      { label: "Rotate Page Left 90°", act: "rot-l" },
      { label: "Organize Pages Grid", act: "mode:organize" },
      { label: "Header / Footer / Bates Numbering", act: "hf-bates" },
      { label: "Add Diagonal Watermark", act: "watermark" },
      { label: "Insert / Merge External PDF…", act: "insert-pdf" },
      { label: "Insert Blank Page", act: "insert-blank" },
      { label: "Mark Redaction Box", act: "tool:redact" },
      { label: "Apply Redactions Permanently", act: "apply-redact" },
      { label: "Strip Hidden Metadata", act: "strip-meta" },
      { label: "Open Signature Vault", act: "sig-vault" },
      { label: "Export Current Page as PNG", act: "export-png" },
      { label: "Extract All Text (.txt)", act: "export-txt" },
      { label: "Compress PDF (Balanced)", act: "compress-pdf" },
      { label: "Toggle Dark / Light Craft", act: "toggle-theme" },
      { label: "Toggle Fullscreen", act: "toggle-fullscreen" },
    ];
    const ov = document.createElement("div");
    ov.className = "modal-backdrop";
    ov.innerHTML = `
      <div class="modal-card" style="width:420px;max-width:92vw">
        <input id="pcc-in" class="input-field" placeholder="Search PDF Craft actions…" />
        <div id="pcc-list" class="pc-cmd-list"></div>
      </div>
    `;
    document.body.appendChild(ov);
    const inp = ov.querySelector<HTMLInputElement>("#pcc-in")!;
    const listEl = ov.querySelector<HTMLElement>("#pcc-list")!;

    const renderList = () => {
      const q = inp.value.trim().toLowerCase();
      const filtered = cmds.filter((c) => !q || c.label.toLowerCase().includes(q));
      listEl.innerHTML = filtered
        .map((c) => `<button class="pc-tool-row" data-pact="${c.act}">${c.label}</button>`)
        .join("");
      listEl.querySelectorAll<HTMLButtonElement>("[data-pact]").forEach((b) => {
        b.onclick = () => {
          ov.remove();
          showCmdPalette = false;
          void runCommandAction(b.dataset.pact!);
        };
      });
    };
    renderList();
    inp.focus();
    inp.oninput = renderList;
    inp.onkeydown = (e) => {
      if (e.key === "Escape") {
        ov.remove();
        showCmdPalette = false;
      } else if (e.key === "Enter") {
        listEl.querySelector<HTMLButtonElement>("[data-pact]")?.click();
      }
    };
    ov.onclick = (e) => {
      if (e.target === ov) {
        ov.remove();
        showCmdPalette = false;
      }
    };
  }

  async function runCommandAction(act: string) {
    const tab = activeTab();
    if (act === "toggle-theme") {
      theme = theme === "dark" ? "light" : "dark";
      localStorage.setItem(THEME_STORE_KEY, theme);
      renderThemeClass();
      const btn = container.querySelector<HTMLButtonElement>("#pc-theme-btn");
      if (btn) btn.textContent = theme === "light" ? "☾" : "☀";
      return;
    }
    if (act === "toggle-fullscreen") {
      await invoke("toggle_editor_fullscreen");
      return;
    }
    if (act.startsWith("mode:")) {
      mode = act.slice(5) as CraftMode;
      updateModePills();
      await renderWorkspace();
      return;
    }
    if (act.startsWith("tool:")) {
      selectTool(act.slice(5) as PdfTool);
      return;
    }
    if (act === "sig-vault") {
      openSignatureModal();
      return;
    }
    if (!tab) return;

    if (act === "rot-r" || act === "rot-l") {
      const p = tab.pdfDoc.getPage(tab.pageIndex);
      const cur = p.getRotation().angle;
      p.setRotation(degrees(cur + (act === "rot-r" ? 90 : -90)));
      await rebuildTabDocument(tab);
      showToast(`Rotated page ${tab.pageIndex + 1}`);
    } else if (act === "insert-blank") {
      const cur = tab.pdfDoc.getPage(tab.pageIndex);
      const { width, height } = cur.getSize();
      tab.pdfDoc.insertPage(tab.pageIndex + 1, [width, height]);
      tab.pageIndex += 1;
      await rebuildTabDocument(tab);
      showToast("Inserted blank page");
    } else if (act === "insert-pdf") {
      await insertPdfPages(tab);
    } else if (act === "hf-bates") {
      await addHeaderFooterBates(tab);
    } else if (act === "watermark") {
      await applyWatermarkToPdf(tab);
    } else if (act === "apply-redact") {
      await applyPermanentRedactions(tab);
    } else if (act === "strip-meta") {
      tab.pdfDoc.setTitle("");
      tab.pdfDoc.setAuthor("");
      tab.pdfDoc.setSubject("");
      tab.pdfDoc.setKeywords([]);
      tab.pdfDoc.setCreator("");
      tab.pdfDoc.setProducer("");
      tab.dirty = true;
      renderInspector();
      renderTabStrip();
      showToast("Stripped hidden PDF metadata");
    } else if (act === "export-png") {
      await exportCurrentPageImage("png");
    } else if (act === "export-txt") {
      await exportAllText();
    } else if (act === "compress-pdf") {
      showToast("Compressing PDF…");
      const res = await invoke<any>("run_conversion", {
        req: {
          jobId: crypto.randomUUID(),
          paths: [tab.filePath],
          target: "cmp-balanced",
          preset: null,
          toDownloads,
          password: null,
          watermark: null,
        },
      });
      if (res?.outputs?.[0]) {
        showToast(`Compressed -> ${res.outputs[0].split(/[\\/]/).pop()}`);
      }
    }
  }

  function wireSubtoolEvents() {
    const tab = activeTab();
    subtoolsEl.querySelector<HTMLButtonElement>("#pc-undo")?.addEventListener("click", undo);
    subtoolsEl.querySelector<HTMLButtonElement>("#pc-redo")?.addEventListener("click", redo);
    subtoolsEl.querySelectorAll<HTMLButtonElement>("[data-tool]").forEach((b) => {
      b.onclick = () => selectTool(b.dataset.tool as PdfTool);
    });
    subtoolsEl.querySelectorAll<HTMLButtonElement>("[data-swatch]").forEach((b) => {
      b.onclick = () => {
        inkColor = b.dataset.swatch!;
        renderSubtools();
      };
    });
    subtoolsEl.querySelector<HTMLInputElement>("#pc-color-pick")?.addEventListener("input", (e) => {
      inkColor = (e.target as HTMLInputElement).value;
    });
    subtoolsEl.querySelector<HTMLSelectElement>("#pc-stroke-sel")?.addEventListener("change", (e) => {
      thickness = Number((e.target as HTMLSelectElement).value);
    });
    subtoolsEl.querySelector<HTMLSelectElement>("#pc-stamp-sel")?.addEventListener("change", (e) => {
      activeStamp = (e.target as HTMLSelectElement).value;
      selectTool("stamp");
    });

    subtoolsEl.querySelector("#pc-fit-w")?.addEventListener("click", () => {
      if (tab) { tab.fitMode = "fit-width"; void renderWorkspace(); }
    });
    subtoolsEl.querySelector("#pc-fit-p")?.addEventListener("click", () => {
      if (tab) { tab.fitMode = "fit-page"; void renderWorkspace(); }
    });
    subtoolsEl.querySelector("#pc-bm-add")?.addEventListener("click", addCustomBookmark);
    subtoolsEl.querySelector("[data-act='search']")?.addEventListener("click", () => {
      showSearchBar = true;
      container.querySelector<HTMLElement>("#pc-searchbar")!.style.display = "flex";
      container.querySelector<HTMLInputElement>("#pc-search-input")!.focus();
    });
    subtoolsEl.querySelector("#pc-rot-l")?.addEventListener("click", () => void runCommandAction("rot-l"));
    subtoolsEl.querySelector("#pc-rot-r")?.addEventListener("click", () => void runCommandAction("rot-r"));
    subtoolsEl.querySelector("#pc-hf-bates")?.addEventListener("click", () => void runCommandAction("hf-bates"));
    subtoolsEl.querySelector("#pc-wm-btn")?.addEventListener("click", () => void runCommandAction("watermark"));
    subtoolsEl.querySelector("#pc-insert-blank")?.addEventListener("click", () => void runCommandAction("insert-blank"));
    subtoolsEl.querySelector("#pc-insert-pdf")?.addEventListener("click", () => void runCommandAction("insert-pdf"));
    subtoolsEl.querySelector("#pc-apply-redact")?.addEventListener("click", () => void runCommandAction("apply-redact"));
    subtoolsEl.querySelector("#pc-strip-meta")?.addEventListener("click", () => void runCommandAction("strip-meta"));
    subtoolsEl.querySelector("#pc-flatten-btn")?.addEventListener("click", async () => {
      if (!tab || !tab.marks.length) return;
      await bakeMarksIntoDocument(tab.pdfDoc, tab.marks);
      tab.marks = [];
      tab.undoStack = [];
      await rebuildTabDocument(tab);
      showToast("Flattened annotations into PDF");
    });
    subtoolsEl.querySelector("#pc-sig-vault")?.addEventListener("click", openSignatureModal);

    // Organize batch controls
    if (tab && mode === "organize") {
      const count = tab.pdfDoc.getPageCount();
      subtoolsEl.querySelector("#pc-org-all")?.addEventListener("click", () => {
        tab.selectedPages = new Set(Array.from({ length: count }, (_, i) => i));
        renderOrganizeGrid(tab);
        renderSubtools();
      });
      subtoolsEl.querySelector("#pc-org-even")?.addEventListener("click", () => {
        tab.selectedPages = new Set(Array.from({ length: count }, (_, i) => i).filter((i) => (i + 1) % 2 === 0));
        renderOrganizeGrid(tab);
        renderSubtools();
      });
      subtoolsEl.querySelector("#pc-org-odd")?.addEventListener("click", () => {
        tab.selectedPages = new Set(Array.from({ length: count }, (_, i) => i).filter((i) => (i + 1) % 2 === 1));
        renderOrganizeGrid(tab);
        renderSubtools();
      });
      const rotateSel = async (deg: number) => {
        const list = tab.selectedPages.size ? Array.from(tab.selectedPages) : [tab.pageIndex];
        for (const i of list) {
          const p = tab.pdfDoc.getPage(i);
          p.setRotation(degrees(p.getRotation().angle + deg));
        }
        await rebuildTabDocument(tab);
        showToast(`Rotated ${list.length} page(s)`);
      };
      subtoolsEl.querySelector("#pc-org-rotl")?.addEventListener("click", () => void rotateSel(-90));
      subtoolsEl.querySelector("#pc-org-rotr")?.addEventListener("click", () => void rotateSel(90));
      subtoolsEl.querySelector("#pc-org-dup")?.addEventListener("click", async () => {
        const list = (tab.selectedPages.size ? Array.from(tab.selectedPages) : [tab.pageIndex]).sort((a, b) => a - b);
        const copied = await tab.pdfDoc.copyPages(tab.pdfDoc, list);
        for (const p of copied) tab.pdfDoc.addPage(p);
        await rebuildTabDocument(tab);
        showToast(`Duplicated ${list.length} page(s)`);
      });
      subtoolsEl.querySelector("#pc-org-extract")?.addEventListener("click", () => void extractSelectedPages(tab));
      subtoolsEl.querySelector("#pc-org-del")?.addEventListener("click", async () => {
        const del = Array.from(tab.selectedPages).sort((a, b) => b - a);
        if (!del.length || del.length >= count) {
          showToast("Keep at least 1 page");
          return;
        }
        for (const idx of del) tab.pdfDoc.removePage(idx);
        tab.marks = tab.marks
          .filter((m) => !tab.selectedPages.has(m.pageIndex))
          .map((m) => {
            const shift = del.filter((d) => d < m.pageIndex).length;
            return { ...m, pageIndex: m.pageIndex - shift };
          });
        tab.selectedPages = new Set([0]);
        tab.pageIndex = 0;
        await rebuildTabDocument(tab, true);
        showToast(`Deleted ${del.length} page(s)`);
      });
    }
  }

  // Global Header & Ribbon Controls
  container.querySelector<HTMLButtonElement>("#pc-tl-close")!.onclick = () => {
    const anyDirty = tabs.some((t) => t.dirty);
    if (anyDirty && !window.confirm("Discard unsaved PDF changes across open tabs?")) return;
    cleanup();
    onClose();
  };
  container.querySelector<HTMLButtonElement>("#pc-tl-min")!.onclick = () => void invoke("minimize_orb_window");
  container.querySelector<HTMLButtonElement>("#pc-tl-full")!.onclick = () => void invoke("toggle_editor_fullscreen");
  container.querySelector<HTMLElement>("#pc-topbar")!.ondblclick = (e) => {
    if ((e.target as HTMLElement).closest("button,.pc-tab")) return;
    void invoke("toggle_editor_fullscreen");
  };
  container.querySelector<HTMLButtonElement>("#pc-toggle-left")!.onclick = () => {
    showLeftDrawer = !showLeftDrawer;
    renderLeftDrawer();
  };
  container.querySelector<HTMLButtonElement>("#pc-dtab-tools")!.onclick = () => {
    drawerView = "tools";
    showLeftDrawer = true;
    renderLeftDrawer();
  };
  container.querySelector<HTMLButtonElement>("#pc-dtab-pages")!.onclick = () => {
    drawerView = "pages";
    showLeftDrawer = true;
    renderLeftDrawer();
  };
  container.querySelector<HTMLButtonElement>("#pc-theme-btn")!.onclick = () => void runCommandAction("toggle-theme");
  container.querySelector<HTMLButtonElement>("#pc-search-btn")!.onclick = () => {
    showSearchBar = !showSearchBar;
    container.querySelector<HTMLElement>("#pc-searchbar")!.style.display = showSearchBar ? "flex" : "none";
    if (showSearchBar) container.querySelector<HTMLInputElement>("#pc-search-input")!.focus();
  };
  container.querySelector<HTMLButtonElement>("#pc-cmd-btn")!.onclick = openCommandPalette;
  container.querySelector<HTMLButtonElement>("#pc-insp-btn")!.onclick = () => {
    showRightInspector = !showRightInspector;
    renderInspector();
  };
  container.querySelectorAll<HTMLButtonElement>("[data-itab]").forEach((b) => {
    b.onclick = () => {
      inspectorTab = b.dataset.itab as InspectorTab;
      showRightInspector = true;
      renderInspector();
    };
  });
  container.querySelectorAll<HTMLButtonElement>("[data-mode]").forEach((b) => {
    b.onclick = () => {
      mode = b.dataset.mode as CraftMode;
      updateModePills();
      void renderWorkspace();
    };
  });

  const openPickerForTabs = async () => {
    const selected = await open({
      multiple: true,
      filters: [{ name: "PDF", extensions: ["pdf"] }],
    });
    const list = Array.isArray(selected) ? selected : selected ? [selected] : [];
    if (list.length) await addTabs(list);
  };
  container.querySelector<HTMLButtonElement>("#pc-add-tab")!.onclick = () => void openPickerForTabs();
  container.querySelector<HTMLButtonElement>("#pc-empty-open")!.onclick = () => void openPickerForTabs();
  container.querySelector<HTMLButtonElement>("#pc-overwrite-btn")!.onclick = () => void saveTab(true);
  container.querySelector<HTMLButtonElement>("#pc-save-btn")!.onclick = () => void saveTab(false);

  // Page & Zoom Pill
  container.querySelector<HTMLButtonElement>("#pc-prev-pg")!.onclick = () => {
    const tab = activeTab();
    if (tab && tab.pageIndex > 0) { tab.pageIndex -= 1; void renderWorkspace(); }
  };
  container.querySelector<HTMLButtonElement>("#pc-next-pg")!.onclick = () => {
    const tab = activeTab();
    if (tab && tab.pageIndex < tab.pdfDoc.getPageCount() - 1) { tab.pageIndex += 1; void renderWorkspace(); }
  };
  container.querySelector<HTMLButtonElement>("#pc-zoom-out")!.onclick = () => {
    const tab = activeTab();
    if (tab) { tab.fitMode = "manual"; tab.zoom = Math.max(0.32, tab.zoom - 0.16); void renderWorkspace(); }
  };
  container.querySelector<HTMLButtonElement>("#pc-zoom-in")!.onclick = () => {
    const tab = activeTab();
    if (tab) { tab.fitMode = "manual"; tab.zoom = Math.min(4.2, tab.zoom + 0.16); void renderWorkspace(); }
  };
  container.querySelector<HTMLButtonElement>("#pc-zoom-label")!.onclick = () => {
    const tab = activeTab();
    if (tab) {
      tab.fitMode = tab.fitMode === "fit-width" ? "fit-page" : "fit-width";
      void renderWorkspace();
    }
  };

  // Search bar handlers
  const searchIn = container.querySelector<HTMLInputElement>("#pc-search-input")!;
  searchIn.onkeydown = (e) => {
    if (e.key === "Enter") void runTextSearch(searchIn.value);
    if (e.key === "Escape") {
      showSearchBar = false;
      container.querySelector<HTMLElement>("#pc-searchbar")!.style.display = "none";
    }
  };
  container.querySelector<HTMLButtonElement>("#pc-search-prev")!.onclick = () => {
    const tab = activeTab();
    if (!tab || !searchMatches.length) return;
    searchCursor = (searchCursor - 1 + searchMatches.length) % searchMatches.length;
    tab.pageIndex = searchMatches[searchCursor].pageIndex;
    void renderWorkspace();
  };
  container.querySelector<HTMLButtonElement>("#pc-search-next")!.onclick = () => {
    const tab = activeTab();
    if (!tab || !searchMatches.length) return;
    searchCursor = (searchCursor + 1) % searchMatches.length;
    tab.pageIndex = searchMatches[searchCursor].pageIndex;
    void renderWorkspace();
  };
  container.querySelector<HTMLButtonElement>("#pc-search-close")!.onclick = () => {
    showSearchBar = false;
    container.querySelector<HTMLElement>("#pc-searchbar")!.style.display = "none";
  };

  // Keyboard shortcuts
  const onKeyDown = (e: KeyboardEvent) => {
    if (destroyed) return;
    const mod = e.metaKey || e.ctrlKey;
    if (mod && e.key.toLowerCase() === "k") {
      e.preventDefault();
      openCommandPalette();
    } else if (mod && e.key.toLowerCase() === "f" && !e.shiftKey) {
      e.preventDefault();
      showSearchBar = true;
      container.querySelector<HTMLElement>("#pc-searchbar")!.style.display = "flex";
      searchIn.focus();
    } else if (mod && e.shiftKey && e.key.toLowerCase() === "f") {
      e.preventDefault();
      void invoke("toggle_editor_fullscreen");
    } else if (mod && e.key.toLowerCase() === "z") {
      if ((e.target as HTMLElement)?.tagName === "INPUT") return;
      e.preventDefault();
      if (e.shiftKey) redo(); else undo();
    } else if (mod && e.key.toLowerCase() === "s") {
      e.preventDefault();
      void saveTab(false);
    } else if ((e.key === "Delete" || e.key === "Backspace") && !["INPUT", "TEXTAREA"].includes((e.target as HTMLElement)?.tagName)) {
      const tab = activeTab();
      if (tab?.selectedMarkId) {
        pushUndo(tab);
        tab.marks = tab.marks.filter((m) => m.id !== tab.selectedMarkId);
        tab.selectedMarkId = null;
        drawMarksOverlay();
        renderInspector();
        renderTabStrip();
      }
    }
  };
  window.addEventListener("keydown", onKeyDown);

  let unlistenFs: UnlistenFn | null = null;
  void listen<boolean>("sazzle://fullscreen-changed", (ev) => {
    isFullscreen = ev.payload;
    const fullBtn = container.querySelector<HTMLElement>("#pc-tl-full");
    if (fullBtn) fullBtn.title = isFullscreen ? "Exit Fullscreen" : "Fullscreen (⌃⌘F)";
  }).then((fn) => {
    unlistenFs = fn;
  });

  function cleanup() {
    destroyed = true;
    window.removeEventListener("keydown", onKeyDown);
    if (unlistenFs) unlistenFs();
    if (toastTimer) window.clearTimeout(toastTimer);
    if (zoomDebounceTimer) window.clearTimeout(zoomDebounceTimer);
  }

  async function addTabs(paths: string[]) {
    for (const p of paths) {
      if (!p) continue;
      const existing = tabs.find((t) => t.filePath === p);
      if (existing) {
        activeTabId = existing.id;
        continue;
      }
      try {
        showToast(`Loading ${p.split(/[\\/]/).pop()}…`);
        const loaded = await loadTabFromPath(p);
        if (destroyed) return;
        tabs.push(loaded);
        activeTabId = loaded.id;
      } catch (err) {
        showToast(`Could not open ${p.split(/[\\/]/).pop()}: ${String(err)}`);
      }
    }
    renderTabStrip();
    await renderWorkspace();
    renderInspector();
  }

  renderDock();
  renderSubtools();
  renderLeftDrawer();
  renderInspector();
  updateCursor();
  if (toastText) showToast(toastText);
  void addTabs(initialPaths);

  return { addTabs };
}
