import { CATALOG_CATEGORIES, CATALOG_ENTRIES, DEFAULT_SLOTS, EDITABLE_RINGS } from "../rings";
import { computeThemeTokens, RING_THEMES } from "../themes";
import type { LookSettings, RingId, WorkspaceConfig, WorkspacesState } from "../types";

export function renderWorkshopPanel(
  container: HTMLElement,
  opts: {
    workspaces: WorkspacesState;
    editingRing: RingId;
    panelSize: string;
    look: LookSettings;
    onUpdateLook: (look: LookSettings) => void;
    onMoveSlot: (index: number, delta: number) => void;
    onSelectWorkspace: (id: string) => void;
    onCreateWorkspace: (name: string) => void;
    onDeleteWorkspace: (id: string) => void;
    onChangeMode: (mode: "rooms" | "direct") => void;
    onSelectEditingRing: (ringId: RingId) => void;
    onToggleSlot: (slotId: string) => void;
    onResetRing: () => void;
    onResizePreset: (sz: string) => void;
    onOpenSettings: () => void;
    onClose: () => void;
  },
) {
  let category = "all";
  let search = "";
  let creatingProfile = false;

  const active: WorkspaceConfig =
    opts.workspaces.workspaces.find((w) => w.id === opts.workspaces.activeId) ?? opts.workspaces.workspaces[0];
  const targetRing: RingId = active.mode === "direct" ? "custom" : opts.editingRing;
  const currentSlots =
    targetRing === "custom"
      ? active.customSlots.length ? active.customSlots : DEFAULT_SLOTS.custom
      : active.roomSlots[targetRing]?.length ? active.roomSlots[targetRing] : DEFAULT_SLOTS[targetRing];

  container.innerHTML = `
    <div class="side-panel ws-obsidian">
      <div class="panel-header ws-header">
        <div class="ws-brand-badge">◎</div>
        <div>
          <div class="panel-title">Ring Workshop</div>
          <div class="muted" style="font-size:10.5px">Customize slices, profiles & radial glass theme</div>
        </div>
        <div class="spacer"></div>
        <div class="ws-seg-group">
          ${["S", "M", "L"].map((s) => `<button class="ws-seg-btn ${opts.panelSize === s ? "is-active" : ""}" data-sz="${s}">${s}</button>`).join("")}
        </div>
        <button class="btn" id="ws-settings">Settings</button>
        <button class="btn btn-primary" id="ws-done">Done</button>
      </div>

      <div class="panel-scroll" style="display:flex;flex-direction:column;gap:12px">
        <div class="v-card" style="padding:12px;margin:0">
          <div style="display:flex;align-items:center;justify-content:space-between;margin-bottom:8px">
            <span class="ws-kicker">WORKSPACE PROFILES</span>
            <div style="display:flex;gap:8px">
              <button class="ws-link-btn" id="ws-new">+ New Profile</button>
              ${!active.builtin ? `<button class="ws-link-btn is-danger" id="ws-del">Delete</button>` : ""}
            </div>
          </div>
          <div style="display:flex;gap:6px;flex-wrap:wrap;margin-bottom:10px">
            ${opts.workspaces.workspaces.map((w) => `<button class="pill ${w.id === active.id ? "active" : ""}" data-ws="${w.id}">${w.name}</button>`).join("")}
          </div>
          <div id="ws-new-form" style="display:none;gap:6px;margin-bottom:10px">
            <input id="ws-new-name" class="input-field" placeholder="Profile name (e.g. Design, Video)…" style="flex:1" />
            <button class="btn btn-primary" id="ws-new-create">Create</button>
            <button class="btn" id="ws-new-cancel">Cancel</button>
          </div>
          <div style="border-top:1px solid var(--border);padding-top:10px;display:flex;align-items:center;gap:8px;flex-wrap:wrap">
            <div class="ws-seg-group">
              <button class="ws-seg-btn ${active.mode === "rooms" ? "is-active" : ""}" data-mode="rooms">All Rooms</button>
              <button class="ws-seg-btn ${active.mode === "direct" ? "is-active" : ""}" data-mode="direct">Direct 1-Click Ring</button>
            </div>
            <div class="spacer"></div>
            ${
              active.mode === "rooms"
                ? `<select id="ws-ring-sel" class="input-field" style="width:auto;padding:4px 8px;font-size:11.5px">
                    ${EDITABLE_RINGS.map((r) => `<option value="${r.id}" ${r.id === targetRing ? "selected" : ""}>${r.group} — ${r.label}</option>`).join("")}
                  </select>`
                : ""
            }
          </div>
        </div>

        <div class="v-card" style="padding:12px;margin:0">
          <div style="display:flex;align-items:center;justify-content:space-between;margin-bottom:8px">
            <span class="ws-kicker">ACTIVE RADIAL SLICES (${currentSlots.length}/10)</span>
            <button class="ws-link-btn" id="ws-reset">Reset Default</button>
          </div>
          <div style="display:flex;gap:6px;flex-wrap:wrap">
            ${currentSlots
              .map((id, idx) => {
                const label = CATALOG_ENTRIES.find((e) => e.item.id === id)?.item.label ?? id;
                return `<div class="ws-slice-chip">
                  <span class="ws-slice-num">${idx + 1}</span>
                  ${idx > 0 ? `<button class="ws-slice-act" data-mv="${idx}:-1" title="Move left">‹</button>` : ""}
                  <span>${label}</span>
                  ${idx < currentSlots.length - 1 ? `<button class="ws-slice-act" data-mv="${idx}:1" title="Move right">›</button>` : ""}
                  <button class="ws-slice-act is-del" data-slot="${id}" title="Remove">×</button>
                </div>`;
              })
              .join("")}
          </div>
        </div>

        <div class="v-card" style="padding:12px;margin:0">
          <div style="display:flex;align-items:center;gap:8px;margin-bottom:9px">
            <span class="ws-kicker">FORMAT &amp; TOOL CATALOG</span>
            <div class="spacer"></div>
            <input id="ws-search" class="input-field" style="width:200px" placeholder="Search 100+ formats & tools…" />
          </div>
          <div style="display:flex;gap:5px;flex-wrap:wrap;margin-bottom:10px" id="ws-cats">
            ${CATALOG_CATEGORIES.map((c) => `<button class="pill ${c.id === category ? "active" : ""}" data-cat="${c.id}">${c.label}</button>`).join("")}
          </div>
          <div id="ws-catalog" style="display:grid;grid-template-columns:repeat(auto-fill,minmax(148px,1fr));gap:7px"></div>
        </div>

        <div class="v-card" style="padding:12px;margin:0">
          <div class="ws-kicker" style="margin-bottom:8px">RING GLASS &amp; ACCENT LOOK</div>
          <div style="display:flex;gap:8px;flex-wrap:wrap;margin-bottom:10px">
            ${RING_THEMES.map((t) => {
              const tok = computeThemeTokens({ ...opts.look, themeId: t.id });
              const sel = opts.look.themeId === t.id;
              return `<button class="ws-theme-btn ${sel ? "is-active" : ""}" data-wth="${t.id}">
                <span class="ws-theme-orb" style="background:${tok.tintCss};border-color:${tok.accentCss}"></span>
                <span>${t.name}</span>
              </button>`;
            }).join("")}
          </div>
          <div style="display:grid;grid-template-columns:1fr 1fr;gap:14px;font-size:11.5px">
            <label style="display:flex;align-items:center;gap:8px"><span class="muted">Frost</span><input id="ws-frost" type="range" min="0.05" max="0.7" step="0.01" value="${opts.look.frost}" style="flex:1;accent-color:var(--rose)"></label>
            <label style="display:flex;align-items:center;gap:8px"><span class="muted">Shade</span><input id="ws-dark" type="range" min="0.1" max="0.85" step="0.01" value="${opts.look.darkness}" style="flex:1;accent-color:var(--gold)"></label>
          </div>
        </div>
      </div>
    </div>
  `;

  const catEl = container.querySelector<HTMLElement>("#ws-catalog")!;
  function renderCatalog() {
    const q = search.trim().toLowerCase();
    const list = CATALOG_ENTRIES.filter((e) => {
      const catOk = category === "all" || e.category === category;
      const qOk = !q || e.item.label.toLowerCase().includes(q) || e.title.toLowerCase().includes(q) || e.item.id.toLowerCase().includes(q);
      return catOk && qOk;
    });
    catEl.innerHTML = list
      .map((e) => {
        const on = currentSlots.includes(e.item.id);
        return `<button class="ws-cat-card ${on ? "is-active" : ""}" data-toggle="${e.item.id}" title="${e.title}">
          <div style="display:flex;justify-content:space-between;align-items:center">
            <span style="font-weight:700;font-size:11.5px">${e.item.label}</span>
            ${on ? `<span style="color:var(--rose);font-size:11px;font-weight:800">✓</span>` : ""}
          </div>
          <div class="muted" style="font-size:10px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${e.title}</div>
        </button>`;
      })
      .join("");
    catEl.querySelectorAll<HTMLButtonElement>("button[data-toggle]").forEach((b) => {
      b.onclick = () => opts.onToggleSlot(b.dataset.toggle!);
    });
  }

  container.querySelectorAll<HTMLButtonElement>("button[data-sz]").forEach((b) => {
    b.onclick = () => opts.onResizePreset(b.dataset.sz!);
  });
  container.querySelector<HTMLButtonElement>("#ws-settings")!.onclick = opts.onOpenSettings;
  container.querySelector<HTMLButtonElement>("#ws-done")!.onclick = opts.onClose;
  container.querySelectorAll<HTMLButtonElement>("button[data-ws]").forEach((b) => {
    b.onclick = () => opts.onSelectWorkspace(b.dataset.ws!);
  });

  const newForm = container.querySelector<HTMLElement>("#ws-new-form")!;
  const newInput = container.querySelector<HTMLInputElement>("#ws-new-name")!;
  container.querySelector<HTMLButtonElement>("#ws-new")!.onclick = () => {
    creatingProfile = !creatingProfile;
    newForm.style.display = creatingProfile ? "flex" : "none";
    if (creatingProfile) { newInput.value = ""; newInput.focus(); }
  };
  container.querySelector<HTMLButtonElement>("#ws-new-cancel")!.onclick = () => {
    creatingProfile = false;
    newForm.style.display = "none";
  };
  container.querySelector<HTMLButtonElement>("#ws-new-create")!.onclick = () => {
    if (newInput.value.trim()) opts.onCreateWorkspace(newInput.value.trim());
  };

  const delBtn = container.querySelector<HTMLButtonElement>("#ws-del");
  if (delBtn) delBtn.onclick = () => opts.onDeleteWorkspace(active.id);

  container.querySelectorAll<HTMLButtonElement>("button[data-mode]").forEach((b) => {
    b.onclick = () => opts.onChangeMode(b.dataset.mode as "rooms" | "direct");
  });
  container.querySelector<HTMLButtonElement>("#ws-reset")!.onclick = opts.onResetRing;

  const ringSel = container.querySelector<HTMLSelectElement>("#ws-ring-sel");
  if (ringSel) ringSel.onchange = () => opts.onSelectEditingRing(ringSel.value as RingId);

  container.querySelectorAll<HTMLButtonElement>("[data-mv]").forEach((b) => {
    b.onclick = () => {
      const [idx, d] = b.dataset.mv!.split(":").map(Number);
      opts.onMoveSlot(idx, d);
    };
  });
  container.querySelectorAll<HTMLButtonElement>("[data-slot]").forEach((b) => {
    b.onclick = () => opts.onToggleSlot(b.dataset.slot!);
  });

  container.querySelector<HTMLInputElement>("#ws-search")!.oninput = (e) => {
    search = (e.target as HTMLInputElement).value;
    renderCatalog();
  };
  container.querySelectorAll<HTMLButtonElement>("#ws-cats button").forEach((b) => {
    b.onclick = () => {
      category = b.dataset.cat!;
      container.querySelectorAll("#ws-cats button").forEach((x) => x.classList.remove("active"));
      b.classList.add("active");
      renderCatalog();
    };
  });

  container.querySelectorAll<HTMLButtonElement>("[data-wth]").forEach((b) => {
    b.onclick = () => opts.onUpdateLook({ ...opts.look, themeId: b.dataset.wth! });
  });
  container.querySelector<HTMLInputElement>("#ws-frost")!.oninput = (e) => {
    opts.onUpdateLook({ ...opts.look, frost: Number((e.target as HTMLInputElement).value) });
  };
  container.querySelector<HTMLInputElement>("#ws-dark")!.oninput = (e) => {
    opts.onUpdateLook({ ...opts.look, darkness: Number((e.target as HTMLInputElement).value) });
  };

  renderCatalog();
}
