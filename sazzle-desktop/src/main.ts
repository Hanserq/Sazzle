import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { open } from "@tauri-apps/plugin-dialog";
import { getCurrentWebview } from "@tauri-apps/api/webview";
import { getCurrentWindow } from "@tauri-apps/api/window";
import {
  buildRings,
  computeCoreText,
  DEFAULT_SLOTS,
  formatBytes,
  resolveOpeningRing,
  ringAngle,
  RING_GEOMETRY,
  segmentSvgPath,
  zoneAtPoint,
} from "./rings";
import { mountPdfStudio, type PdfStudioHandle } from "./studios/pdfStudio";
import { mountPhotoStudio } from "./studios/photoStudio";
import { mountSummaryPanel } from "./studios/summaryPanel";
import { renderWorkshopPanel } from "./studios/workshopPanel";
import { computeThemeTokens } from "./themes";
import type {
  BatchResult,
  BootstrapPayload,
  CompressEstimate,
  ConversionProgressEvent,
  CoreStatus,
  RingId,
  SidePanelMode,
  StoredSettings,
  WorkspacesState,
} from "./types";
import { mountSettingsView } from "./views/settingsView";
import { mountTrayView } from "./views/trayView";

async function mountOrbView(root: HTMLElement, boot: BootstrapPayload) {
  let settings: StoredSettings = boot.settings;
  let workspaces: WorkspacesState = boot.workspaces;
  let isDragging = false;
  let draggedPaths: string[] = [];
  let pickingPaths: string[] | null = null;
  let ringId: RingId = "category";
  let savedRingBeforeAlt: RingId | null = null;
  let altDown = false;
  let hoveredId: string | null = null;
  let activePreset: string | null = null;
  let estimates: Record<string, CompressEstimate> = {};
  let sidePanel: SidePanelMode = { kind: "none" };
  let pdfStudioHandle: PdfStudioHandle | null = null;
  let workshopEditingRing: RingId = "photo";
  let panelSize = "M";
  let status: CoreStatus | null = null;
  let activeJobId: string | null = null;
  let navTimer: number | null = null;
  let navLatch: { ringId: RingId; index: number } | null = null;
  let clearStatusTimer: number | null = null;

  const activeWorkspace = () =>
    workspaces.workspaces.find((w) => w.id === workspaces.activeId) ?? workspaces.workspaces[0];
  const defaultOpenRing = (): RingId => (activeWorkspace().mode === "direct" ? "custom" : "category");
  const isWorkshopOpen = () => sidePanel.kind === "workshop";
  const isRingOpen = () => isDragging || pickingPaths !== null || isWorkshopOpen();

  async function syncWindowSize() {
    if (sidePanel.kind === "photo" || sidePanel.kind === "pdf") {
      await invoke("resize_orb_window", { width: 1180, height: 780, resizable: true });
    } else if (sidePanel.kind === "workshop" || sidePanel.kind === "summary") {
      const w = panelSize === "S" ? 780 : panelSize === "L" ? 1040 : 900;
      const h = panelSize === "S" ? 560 : panelSize === "L" ? 700 : 620;
      await invoke("resize_orb_window", { width: w, height: h, resizable: false });
    } else {
      await invoke("resize_orb_window", { width: 340, height: 340, resizable: false });
    }
  }

  function setCoreStatus(next: CoreStatus | null, clearMs?: number) {
    if (clearStatusTimer) window.clearTimeout(clearStatusTimer);
    status = next;
    if (clearMs && next) {
      clearStatusTimer = window.setTimeout(() => {
        if (status?.tone !== "busy") {
          status = null;
          render();
        }
      }, clearMs);
    }
    render();
  }

  function cancelNavTimer() {
    if (navTimer !== null) {
      window.clearTimeout(navTimer);
      navTimer = null;
    }
  }

  function openPicking(paths: string[]) {
    pickingPaths = paths;
    isDragging = false;
    draggedPaths = [];
    ringId = resolveOpeningRing(paths, activeWorkspace());
    activePreset = null;
    hoveredId = null;
    render();
  }

  async function promptInput(title: string, placeholder: string, isPassword: boolean): Promise<string | null> {
    return new Promise((resolve) => {
      const overlay = document.createElement("div");
      overlay.className = "modal-backdrop";
      overlay.innerHTML = `
        <div class="modal-card">
          <div style="font-weight:700;font-size:13.5px">${title}</div>
          <input id="pm-in" class="input-field" type="${isPassword ? "password" : "text"}" placeholder="${placeholder}" />
          <div style="display:flex;gap:8px;justify-content:flex-end">
            <button class="btn" id="pm-cancel">Cancel</button>
            <button class="btn btn-primary" id="pm-ok">Continue</button>
          </div>
        </div>
      `;
      document.body.appendChild(overlay);
      const inp = overlay.querySelector<HTMLInputElement>("#pm-in")!;
      inp.focus();
      const finish = (val: string | null) => { overlay.remove(); resolve(val); };
      overlay.querySelector<HTMLButtonElement>("#pm-cancel")!.onclick = () => finish(null);
      overlay.querySelector<HTMLButtonElement>("#pm-ok")!.onclick = () => finish(inp.value);
      inp.onkeydown = (e) => {
        if (e.key === "Enter") finish(inp.value);
        if (e.key === "Escape") finish(null);
      };
    });
  }

  async function executeAction(paths: string[], target: string, preset: string | null) {
    if (!paths.length) return;
    if (target === "photo-edit") {
      sidePanel = { kind: "photo", path: paths[0], toDownloads: false };
      await syncWindowSize();
      render();
      return;
    }
    if (target === "pdf-edit" || target === "pdf-pages") {
      const pdfPaths = paths.filter((p) => p.toLowerCase().endsWith(".pdf"));
      const openPaths = pdfPaths.length ? pdfPaths : paths;
      if (sidePanel.kind === "pdf" && pdfStudioHandle) {
        for (const p of openPaths) {
          if (!sidePanel.paths.includes(p)) sidePanel.paths.push(p);
        }
        void pdfStudioHandle.addTabs(openPaths);
        return;
      }
      sidePanel = { kind: "pdf", paths: openPaths, toDownloads: false };
      await syncWindowSize();
      render();
      return;
    }
    if (target === "ai-summary") {
      sidePanel = { kind: "summary", path: paths[0] };
      await syncWindowSize();
      render();
      return;
    }

    let password: string | null = null;
    let watermark: string | null = null;
    if (target === "zip-lock" || target === "7z-lock") {
      password = await promptInput("Lock Archive with AES-256", "Password (4+ chars)", true);
      if (!password) return;
    }
    if (target === "pdf-watermark") {
      watermark = await promptInput("PDF Watermark Text", "CONFIDENTIAL", false);
      if (!watermark) return;
    }

    const jobId = crypto.randomUUID();
    activeJobId = jobId;
    setCoreStatus({
      title: "Working",
      hint: paths.length === 1 ? paths[0].split(/[\\/]/).pop() ?? "file" : `${paths.length} files`,
      tone: "busy",
      progress: 0.04,
      outputs: [],
    });

    try {
      const res = await invoke<BatchResult>("run_conversion", {
        req: {
          jobId,
          paths,
          target,
          toDownloads: false,
          preset,
          password,
          watermark,
          resizeId: settings.resizeId,
          qualityId: settings.qualityId,
        },
      });
      activeJobId = null;
      if (res.errors.length && !res.outputs.length) {
        setCoreStatus({ title: "Failed", hint: res.errors[0], tone: "error", outputs: [] }, 5000);
      } else {
        const first = res.outputs[0]?.split(/[\\/]/).pop() ?? "Done";
        setCoreStatus(
          {
            title: res.errors.length ? `${res.errors.length} failed` : "Done",
            hint: res.outputs.length === 1 ? first : `${res.outputs.length} files · click to show`,
            tone: "ok",
            outputs: res.outputs,
          },
          6000,
        );
      }
    } catch (e) {
      activeJobId = null;
      setCoreStatus({ title: "Failed", hint: String(e), tone: "error", outputs: [] }, 5000);
    }
  }

  function handlePointerOnStage(x: number, y: number, fromDrag: boolean) {
    if (!isRingOpen()) return;
    const count = isDragging ? draggedPaths.length : (pickingPaths?.length ?? 0);
    const rings = buildRings(activeWorkspace(), count > 1 && !isWorkshopOpen());
    const ring = rings[isWorkshopOpen() ? (activeWorkspace().mode === "direct" ? "custom" : workshopEditingRing) : ringId] ?? rings.category;
    const detail = zoneAtPoint(x, y, ring);
    if (detail.zone === "core" || !detail.item) {
      navLatch = null;
      cancelNavTimer();
      if (hoveredId !== null) { hoveredId = null; renderOrbOnly(); }
      return;
    }
    if (navLatch && navLatch.ringId === ring.id && navLatch.index === detail.index) {
      return;
    }
    navLatch = null;
    const item = detail.item;
    if (item.disabled) return;
    if ((fromDrag || pickingPaths) && item.nav && !isWorkshopOpen()) {
      if (hoveredId !== item.id) { hoveredId = item.id; renderOrbOnly(); }
      cancelNavTimer();
      const targetNav = item.nav;
      navTimer = window.setTimeout(() => {
        ringId = targetNav;
        const nextRing = buildRings(activeWorkspace(), count > 1)[ringId];
        const land = nextRing ? zoneAtPoint(x, y, nextRing) : null;
        if (land?.item?.nav) navLatch = { ringId, index: land.index };
        hoveredId = null;
        renderOrbOnly();
      }, 200);
      return;
    }
    cancelNavTimer();
    if (item.preset) activePreset = item.id;
    if (hoveredId !== item.id) { hoveredId = item.id; renderOrbOnly(); }
  }

  function renderOrbOnly() {
    const shell = root.querySelector<HTMLElement>("#orb-stage");
    if (!shell) return;
    const openState = isRingOpen();
    const count = isDragging ? draggedPaths.length : (pickingPaths?.length ?? 0);
    const rings = buildRings(activeWorkspace(), count > 1 && !isWorkshopOpen());
    const activeRingId: RingId = isWorkshopOpen()
      ? (activeWorkspace().mode === "direct" ? "custom" : workshopEditingRing)
      : ringId;
    const ring = rings[activeRingId] ?? rings.category;
    const tokens = computeThemeTokens(settings.look);
    const coreText = computeCoreText({
      open: openState,
      dragging: isDragging,
      workshopOpen: isWorkshopOpen(),
      ringId: activeRingId,
      rings,
      hoveredId,
      preset: activePreset,
      estimates,
      fileCount: count,
      activeWorkspace: activeWorkspace(),
      status,
    });

    shell.classList.toggle("open", openState);

    const svg = shell.querySelector<SVGSVGElement>(".wheel-svg")!;
    svg.innerHTML = ring.items
      .map((item, idx) => {
        const hovered = hoveredId === item.id;
        const isBack = item.id === "back";
        const isPreset = activePreset === item.id;
        const mid = ringAngle(ring, idx);
        const pop = hovered ? RING_GEOMETRY.hoverPop : 0;
        const tx = Math.cos(mid) * pop;
        const ty = Math.sin(mid) * pop;
        const lx = RING_GEOMETRY.stageSize / 2 + Math.cos(mid) * RING_GEOMETRY.labelRadius;
        const ly = RING_GEOMETRY.stageSize / 2 + Math.sin(mid) * RING_GEOMETRY.labelRadius;
        const fill = item.disabled
          ? "rgba(255,255,255,0.04)"
          : isBack
            ? hovered ? "#5eead4" : "rgba(6, 102, 102, 0.94)"
            : hovered
              ? tokens.accentCss
              : isPreset
                ? tokens.accentSecondaryCss
                : tokens.frostCss;
        const stroke = hovered ? (isBack ? "#5eead4" : tokens.accentCss) : isBack ? "rgba(94,234,212,0.8)" : "rgba(255,255,255,0.28)";
        const textColor = hovered ? (isBack ? "#000" : tokens.accentTextCss) : "#fff";
        const est = estimates[item.id];
        const subText = est?.after ? `≈ ${formatBytes(est.after)}` : item.sub;

        return `<g class="slice-group" data-idx="${idx}" style="transform:translate(${tx.toFixed(1)}px,${ty.toFixed(1)}px)">
          <path d="${segmentSvgPath(ring, idx)}" fill="${fill}" stroke="${stroke}" stroke-width="${hovered ? 1.5 : 0.9}" />
          <text class="slice-label" x="${lx.toFixed(1)}" y="${(subText ? ly - 5 : ly).toFixed(1)}" fill="${textColor}" font-size="${item.label.length > 7 ? 9.5 : 11}">${item.label}</text>
          ${subText ? `<text class="slice-sub" x="${lx.toFixed(1)}" y="${(ly + 7).toFixed(1)}" fill="${textColor}" opacity="0.82">${subText}</text>` : ""}
        </g>`;
      })
      .join("");

    const core = shell.querySelector<HTMLElement>(".orb-core")!;
    core.style.background = `radial-gradient(circle at 32% 16%, rgba(255,255,255,0.15), transparent 60%), ${tokens.tintCss}`;
    core.className = `orb-core ${status ? `tone-${status.tone}` : ""}`;

    const circ = 2 * Math.PI * 52;
    const progFrac = status?.tone === "busy" ? Math.min(1, Math.max(0.04, status.progress ?? 0.04)) : 0;
    const progEl = core.querySelector<SVGCircleElement>("#orb-prog")!;
    progEl.style.display = status?.tone === "busy" ? "block" : "none";
    progEl.setAttribute("stroke", tokens.accentCss);
    progEl.setAttribute("stroke-dasharray", `${circ}`);
    progEl.setAttribute("stroke-dashoffset", `${circ * (1 - progFrac)}`);

    core.querySelector<HTMLElement>(".core-title")!.textContent = coreText.title;
    core.querySelector<HTMLElement>(".core-hint")!.textContent = coreText.hint;
    const badgeBtn = core.querySelector<HTMLButtonElement>(".core-badge")!;
    if (status?.tone === "busy") {
      badgeBtn.style.display = "inline-block";
      badgeBtn.textContent = "Cancel";
      badgeBtn.style.color = "#fff";
      badgeBtn.onclick = (e) => {
        e.stopPropagation();
        if (activeJobId) invoke("cancel_conversion", { jobId: activeJobId });
        activeJobId = null;
        setCoreStatus({ title: "Cancelled", hint: "Stopped", tone: "ok", outputs: [] }, 2200);
      };
    } else if (coreText.badge) {
      badgeBtn.style.display = "inline-block";
      badgeBtn.textContent = coreText.badge;
      badgeBtn.style.color = tokens.accentCss;
      badgeBtn.onclick = (e) => {
        e.stopPropagation();
        if (!openState && coreText.badge === "Customize") {
          sidePanel = { kind: "workshop" };
          syncWindowSize().then(() => render());
        }
      };
    } else {
      badgeBtn.style.display = "none";
    }
  }

  function render() {
    if (sidePanel.kind === "photo") {
      pdfStudioHandle = null;
      root.innerHTML = `<div class="stage-shell has-studio" id="studio-host"></div>`;
      mountPhotoStudio(
        root.querySelector("#studio-host")!,
        sidePanel.path,
        sidePanel.toDownloads,
        async (out) => {
          sidePanel = { kind: "none" };
          await syncWindowSize();
          setCoreStatus({ title: "Saved", hint: out.split(/[\\/]/).pop() ?? "Photo", tone: "ok", outputs: [out] }, 6000);
        },
        async () => {
          sidePanel = { kind: "none" };
          await syncWindowSize();
          render();
        },
      );
      return;
    }
    if (sidePanel.kind === "pdf") {
      root.innerHTML = `<div class="stage-shell has-studio" id="studio-host"></div>`;
      pdfStudioHandle = mountPdfStudio(
        root.querySelector("#studio-host")!,
        sidePanel.paths,
        sidePanel.toDownloads,
        async (out) => {
          pdfStudioHandle = null;
          sidePanel = { kind: "none" };
          await syncWindowSize();
          setCoreStatus({ title: "Saved PDF", hint: out.split(/[\\/]/).pop() ?? "PDF", tone: "ok", outputs: [out] }, 6000);
        },
        async () => {
          pdfStudioHandle = null;
          sidePanel = { kind: "none" };
          await syncWindowSize();
          render();
        },
      );
      return;
    }
    pdfStudioHandle = null;

    root.innerHTML = `
      <div class="stage-shell">
        <div class="orb-stage" id="orb-stage">
          <svg class="wheel-svg" viewBox="0 0 300 300"></svg>
          <div class="orb-core" id="orb-core">
            <div class="orb-core-ring"></div>
            <svg class="progress-svg" viewBox="0 0 112 112">
              <circle id="orb-prog" cx="56" cy="56" r="52" fill="none" stroke-width="3" stroke-linecap="round" />
            </svg>
            <button class="core-close" id="orb-close" title="Hide Orb (Esc)">✕</button>
            <div class="core-title">Convert</div>
            <div class="core-hint">Drop files here</div>
            <button class="core-badge"></button>
          </div>
        </div>
        ${sidePanel.kind === "workshop" || sidePanel.kind === "summary" ? `<div id="side-host" style="flex:1;height:100%;min-width:0"></div>` : ""}
      </div>
    `;

    const stage = root.querySelector<HTMLElement>("#orb-stage")!;
    const core = root.querySelector<HTMLElement>("#orb-core")!;

    stage.onmousemove = (e) => {
      const rect = stage.getBoundingClientRect();
      handlePointerOnStage(e.clientX - rect.left, e.clientY - rect.top, false);
    };
    stage.onmouseleave = () => {
      cancelNavTimer();
      if (hoveredId !== null) { hoveredId = null; renderOrbOnly(); }
    };
    stage.onclick = async (e) => {
      const rect = stage.getBoundingClientRect();
      const x = e.clientX - rect.left;
      const y = e.clientY - rect.top;
      if (isWorkshopOpen()) {
        const rings = buildRings(activeWorkspace(), false);
        const targetR = activeWorkspace().mode === "direct" ? "custom" : workshopEditingRing;
        const det = zoneAtPoint(x, y, rings[targetR]);
        if (det.item && det.item.id !== "back") {
          toggleWorkshopSlot(det.item.id);
        }
        return;
      }
      if (!pickingPaths) return;
      const rings = buildRings(activeWorkspace(), pickingPaths.length > 1);
      const det = zoneAtPoint(x, y, rings[ringId] ?? rings.category);
      if (det.zone === "core") {
        pickingPaths = null;
        ringId = defaultOpenRing();
        renderOrbOnly();
        return;
      }
      if (det.item && !det.item.disabled) {
        if (det.item.nav) {
          ringId = det.item.nav;
          hoveredId = null;
          renderOrbOnly();
        } else {
          const paths = pickingPaths;
          const t = det.item.preset ? "same" : det.item.id;
          const p = det.item.preset ? det.item.id : activePreset;
          pickingPaths = null;
          ringId = defaultOpenRing();
          renderOrbOnly();
          await executeAction(paths, t, p);
        }
      }
    };

    let downPos: { x: number; y: number } | null = null;
    core.onmousedown = (e) => {
      if (e.button !== 0 || (e.target as HTMLElement).closest("button")) return;
      downPos = { x: e.clientX, y: e.clientY };
    };
    core.onmousemove = (e) => {
      if (downPos && !isRingOpen() && Math.hypot(e.clientX - downPos.x, e.clientY - downPos.y) > 4) {
        downPos = null;
        getCurrentWindow().startDragging();
      }
    };
    core.onclick = async (e) => {
      if ((e.target as HTMLElement).closest("button")) return;
      if (isRingOpen()) return;
      if (status?.outputs.length) {
        await invoke("reveal_in_folder", { path: status.outputs[0] });
        return;
      }
      const picked = await open({ multiple: true });
      if (picked) openPicking(Array.isArray(picked) ? picked : [picked]);
    };

    core.oncontextmenu = (e) => {
      e.preventDefault();
      document.querySelector(".ctx-menu")?.remove();
      const menu = document.createElement("div");
      menu.className = "ctx-menu";
      menu.style.left = `${Math.min(e.clientX, window.innerWidth - 200)}px`;
      menu.style.top = `${Math.min(e.clientY, window.innerHeight - 210)}px`;
      menu.innerHTML = `
        <button class="ctx-item" id="cm-pick">Pick Files…</button>
        <button class="ctx-item" id="cm-ws">Ring Workshop…</button>
        <button class="ctx-item" id="cm-st">Settings & Modules…</button>
        <button class="ctx-item" id="cm-tr">Command Center…</button>
        <div class="ctx-sep"></div>
        <button class="ctx-item" id="cm-hide">Hide Orb (Esc)</button>
        <button class="ctx-item" id="cm-quit" style="color:#f87171">Quit Sazzle</button>
      `;
      document.body.appendChild(menu);
      const closeMenu = () => menu.remove();
      window.addEventListener("click", closeMenu, { once: true });
      menu.querySelector<HTMLButtonElement>("#cm-pick")!.onclick = async () => {
        const picked = await open({ multiple: true });
        if (picked) openPicking(Array.isArray(picked) ? picked : [picked]);
      };
      menu.querySelector<HTMLButtonElement>("#cm-ws")!.onclick = () => {
        sidePanel = { kind: "workshop" };
        syncWindowSize().then(() => render());
      };
      menu.querySelector<HTMLButtonElement>("#cm-st")!.onclick = () => invoke("open_window", { kind: "settings", tab: null });
      menu.querySelector<HTMLButtonElement>("#cm-tr")!.onclick = () => invoke("open_window", { kind: "tray", tab: null });
      menu.querySelector<HTMLButtonElement>("#cm-hide")!.onclick = () => invoke("set_orb_visible", { visible: false });
      menu.querySelector<HTMLButtonElement>("#cm-quit")!.onclick = () => invoke("quit_app");
    };

    root.querySelector<HTMLButtonElement>("#orb-close")!.onclick = (e) => {
      e.stopPropagation();
      invoke("set_orb_visible", { visible: false });
    };

    if (sidePanel.kind === "workshop") {
      renderWorkshopPanel(root.querySelector("#side-host")!, {
        workspaces,
        editingRing: workshopEditingRing,
        panelSize,
        look: settings.look,
        onUpdateLook: async (look) => {
          settings = await invoke<StoredSettings>("save_settings", { next: { ...settings, look } });
          renderOrbOnly();
        },
        onMoveSlot: async (index, delta) => {
          const cur = activeWorkspace();
          const targetR: RingId = cur.mode === "direct" ? "custom" : workshopEditingRing;
          const base = [...(targetR === "custom"
            ? (cur.customSlots.length ? cur.customSlots : DEFAULT_SLOTS.custom)
            : (cur.roomSlots[targetR]?.length ? cur.roomSlots[targetR] : DEFAULT_SLOTS[targetR]))];
          const dest = index + delta;
          if (index < 0 || index >= base.length || dest < 0 || dest >= base.length) return;
          [base[index], base[dest]] = [base[dest], base[index]];
          const nextState: WorkspacesState = {
            ...workspaces,
            workspaces: workspaces.workspaces.map((w) => {
              if (w.id !== cur.id) return w;
              if (targetR === "custom") return { ...w, customSlots: base };
              return { ...w, roomSlots: { ...w.roomSlots, [targetR]: base } };
            }),
          };
          workspaces = await invoke<WorkspacesState>("save_workspaces", { next: nextState });
          render();
        },
        onSelectWorkspace: async (id) => {
          workspaces = await invoke<WorkspacesState>("save_workspaces", { next: { ...workspaces, activeId: id } });
          render();
        },
        onCreateWorkspace: async (name) => {
          const nw = { id: crypto.randomUUID(), name, mode: "direct" as const, customSlots: [...DEFAULT_SLOTS.custom], roomSlots: {}, builtin: false };
          workspaces = await invoke<WorkspacesState>("save_workspaces", {
            next: { activeId: nw.id, workspaces: [...workspaces.workspaces, nw] },
          });
          render();
        },
        onDeleteWorkspace: async (id) => {
          const list = workspaces.workspaces.filter((w) => w.id !== id);
          workspaces = await invoke<WorkspacesState>("save_workspaces", {
            next: { activeId: list[0]?.id ?? "all-rooms", workspaces: list },
          });
          render();
        },
        onChangeMode: async (mode) => {
          const next = {
            ...workspaces,
            workspaces: workspaces.workspaces.map((w) => (w.id === workspaces.activeId ? { ...w, mode } : w)),
          };
          workspaces = await invoke<WorkspacesState>("save_workspaces", { next });
          render();
        },
        onSelectEditingRing: (rid) => {
          workshopEditingRing = rid;
          render();
        },
        onToggleSlot: toggleWorkshopSlot,
        onResetRing: async () => {
          const targetR = activeWorkspace().mode === "direct" ? "custom" : workshopEditingRing;
          const next = {
            ...workspaces,
            workspaces: workspaces.workspaces.map((w) => {
              if (w.id !== workspaces.activeId) return w;
              if (targetR === "custom") return { ...w, customSlots: [...DEFAULT_SLOTS.custom] };
              const rs = { ...w.roomSlots };
              delete rs[targetR];
              return { ...w, roomSlots: rs };
            }),
          };
          workspaces = await invoke<WorkspacesState>("save_workspaces", { next });
          render();
        },
        onResizePreset: async (sz) => {
          panelSize = sz;
          await syncWindowSize();
          render();
        },
        onOpenSettings: () => invoke("open_window", { kind: "settings", tab: "modules" }),
        onClose: async () => {
          sidePanel = { kind: "none" };
          await syncWindowSize();
          render();
        },
      });
    } else if (sidePanel.kind === "summary") {
      mountSummaryPanel(
        root.querySelector("#side-host")!,
        sidePanel.path,
        false,
        (out) => setCoreStatus({ title: "Saved", hint: out.split(/[\\/]/).pop() ?? "Summary", tone: "ok", outputs: [out] }, 6000),
        async () => {
          sidePanel = { kind: "none" };
          await syncWindowSize();
          render();
        },
      );
    }

    renderOrbOnly();
  }

  async function toggleWorkshopSlot(slotId: string) {
    const cur = activeWorkspace();
    const targetR: RingId = cur.mode === "direct" ? "custom" : workshopEditingRing;
    const base = targetR === "custom"
      ? (cur.customSlots.length ? cur.customSlots : DEFAULT_SLOTS.custom)
      : (cur.roomSlots[targetR]?.length ? cur.roomSlots[targetR] : DEFAULT_SLOTS[targetR]);
    let nextSlots = [...base];
    if (nextSlots.includes(slotId)) {
      if (nextSlots.length <= 2) return;
      nextSlots = nextSlots.filter((s) => s !== slotId);
    } else {
      if (nextSlots.length >= 10) return;
      nextSlots.push(slotId);
    }
    const nextState: WorkspacesState = {
      ...workspaces,
      workspaces: workspaces.workspaces.map((w) => {
        if (w.id !== cur.id) return w;
        if (targetR === "custom") return { ...w, customSlots: nextSlots };
        return { ...w, roomSlots: { ...w.roomSlots, [targetR]: nextSlots } };
      }),
    };
    workspaces = await invoke<WorkspacesState>("save_workspaces", { next: nextState });
    render();
  }

  window.addEventListener("keydown", async (e) => {
    if (e.key === "Escape") {
      if (pickingPaths) { pickingPaths = null; ringId = defaultOpenRing(); renderOrbOnly(); }
      else if (sidePanel.kind === "workshop" || sidePanel.kind === "summary") {
        sidePanel = { kind: "none" };
        await syncWindowSize();
        render();
      } else if (sidePanel.kind === "none") {
        invoke("set_orb_visible", { visible: false });
      }
    }
    if (e.key === "Alt" && isRingOpen() && !isWorkshopOpen() && !altDown) {
      altDown = true;
      savedRingBeforeAlt = ringId;
      ringId = "size";
      hoveredId = null;
      const paths = pickingPaths ?? draggedPaths;
      if (paths.length) {
        const list = await invoke<CompressEstimate[]>("estimate_compression", { paths });
        estimates = Object.fromEntries(list.map((x) => [x.id, x]));
      }
      renderOrbOnly();
    }
  });

  window.addEventListener("keyup", (e) => {
    if (e.key === "Alt" && altDown) {
      altDown = false;
      ringId = savedRingBeforeAlt ?? defaultOpenRing();
      savedRingBeforeAlt = null;
      hoveredId = null;
      renderOrbOnly();
    }
  });

  getCurrentWebview().onDragDropEvent(async (ev) => {
    const p = ev.payload;
    if (sidePanel.kind === "pdf" && pdfStudioHandle) {
      if (p.type === "drop") {
        const pdfs = p.paths.filter((x) => x.toLowerCase().endsWith(".pdf"));
        if (pdfs.length) {
          for (const item of pdfs) {
            if (!sidePanel.paths.includes(item)) sidePanel.paths.push(item);
          }
          await pdfStudioHandle.addTabs(pdfs);
        }
      }
      return;
    }
    if (sidePanel.kind === "photo") {
      return;
    }
    const stage = root.querySelector<HTMLElement>("#orb-stage");
    const rect = stage?.getBoundingClientRect();
    const x = rect ? (p as any).position.x - rect.left : 150;
    const y = rect ? (p as any).position.y - rect.top : 150;

    if (p.type === "enter") {
      draggedPaths = p.paths;
      isDragging = true;
      pickingPaths = null;
      ringId = resolveOpeningRing(p.paths, activeWorkspace());
      activePreset = null;
      renderOrbOnly();
      handlePointerOnStage(x, y, true);
    } else if (p.type === "over") {
      handlePointerOnStage(x, y, true);
    } else if (p.type === "leave") {
      cancelNavTimer();
      isDragging = false;
      draggedPaths = [];
      hoveredId = null;
      ringId = defaultOpenRing();
      renderOrbOnly();
    } else if (p.type === "drop") {
      cancelNavTimer();
      const paths = p.paths;
      const rings = buildRings(activeWorkspace(), paths.length > 1);
      const activeR = rings[ringId] ?? rings.category;
      const det = zoneAtPoint(x, y, activeR);
      isDragging = false;
      draggedPaths = [];
      hoveredId = null;
      if (det.zone === "core" || !det.item || det.item.disabled) {
        openPicking(paths);
        return;
      }
      if (det.item.nav) {
        openPicking(paths);
        ringId = det.item.nav;
        renderOrbOnly();
        return;
      }
      const target = det.item.preset ? "same" : det.item.id;
      const preset = det.item.preset ? det.item.id : activePreset;
      ringId = defaultOpenRing();
      activePreset = null;
      renderOrbOnly();
      await executeAction(paths, target, preset);
    }
  });

  listen<ConversionProgressEvent>("sazzle://progress", (ev) => {
    if (ev.payload.jobId !== activeJobId) return;
    const frac = ev.payload.total > 0 ? ev.payload.done / ev.payload.total : 0.05;
    status = {
      title: `${Math.round(frac * 100)}%`,
      hint: ev.payload.note ?? `${ev.payload.done}/${ev.payload.total}`,
      tone: "busy",
      progress: frac,
      outputs: [],
    };
    renderOrbOnly();
  });

  listen<StoredSettings>("sazzle://settings-updated", (ev) => { settings = ev.payload; renderOrbOnly(); });
  listen<WorkspacesState>("sazzle://workspaces-updated", (ev) => { workspaces = ev.payload; render(); });
  listen<string[]>("sazzle://selection-picked", (ev) => { openPicking(ev.payload); });
  listen<boolean>("sazzle://open-workshop", async () => {
    sidePanel = { kind: "workshop" };
    await syncWindowSize();
    render();
  });

  render();
}

async function bootApp() {
  const root = document.getElementById("app")!;
  const boot = await invoke<BootstrapPayload>("get_bootstrap");
  const params = new URLSearchParams(window.location.search);
  const view = params.get("view") ?? "orb";
  if (view === "tray") {
    await mountTrayView(root, boot);
  } else if (view === "settings") {
    await mountSettingsView(root, boot, params.get("tab") ?? undefined);
  } else {
    await mountOrbView(root, boot);
  }
}

bootApp();
