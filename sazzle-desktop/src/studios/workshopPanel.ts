import { CATALOG_CATEGORIES, CATALOG_ENTRIES, DEFAULT_SLOTS, EDITABLE_RINGS } from "../rings";
import type { RingId, WorkspaceConfig, WorkspacesState } from "../types";

export function renderWorkshopPanel(
  container: HTMLElement,
  opts: {
    workspaces: WorkspacesState;
    editingRing: RingId;
    panelSize: string;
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

  const active: WorkspaceConfig =
    opts.workspaces.workspaces.find((w) => w.id === opts.workspaces.activeId) ?? opts.workspaces.workspaces[0];
  const targetRing: RingId = active.mode === "direct" ? "custom" : opts.editingRing;
  const currentSlots =
    targetRing === "custom"
      ? active.customSlots.length ? active.customSlots : DEFAULT_SLOTS.custom
      : active.roomSlots[targetRing]?.length ? active.roomSlots[targetRing] : DEFAULT_SLOTS[targetRing];

  container.innerHTML = `
    <div class="side-panel">
      <div class="panel-header">
        <span class="panel-title">Ring Workshop</span>
        <div class="spacer"></div>
        ${["S", "M", "L"].map((s) => `<button class="pill ${opts.panelSize === s ? "active" : ""}" data-sz="${s}">${s}</button>`).join("")}
        <button class="btn" id="ws-settings">Modules & Settings</button>
        <button class="btn btn-primary" id="ws-done">Done</button>
      </div>
      <div class="panel-scroll">
        <div style="display:flex;align-items:center;justify-content:space-between;margin-bottom:6px">
          <span class="muted" style="font-size:10px;font-weight:700;letter-spacing:0.6px">PROFILE</span>
          <div style="display:flex;gap:8px">
            <button class="btn" id="ws-new" style="padding:2px 8px;font-size:11px">+ New Profile</button>
            ${!active.builtin ? `<button class="btn" id="ws-del" style="padding:2px 8px;font-size:11px;color:#f87171">Delete</button>` : ""}
          </div>
        </div>
        <div style="display:flex;gap:6px;flex-wrap:wrap;margin-bottom:14px">
          ${opts.workspaces.workspaces.map((w) => `<button class="pill ${w.id === active.id ? "active" : ""}" data-ws="${w.id}">${w.name}</button>`).join("")}
        </div>

        <div style="display:flex;align-items:center;gap:8px;margin-bottom:12px">
          <span class="muted" style="font-size:10px;font-weight:700">WHEEL MODE:</span>
          <button class="pill ${active.mode === "rooms" ? "active" : ""}" data-mode="rooms">Rooms</button>
          <button class="pill ${active.mode === "direct" ? "active" : ""}" data-mode="direct">Direct Ring</button>
          <div class="spacer"></div>
          <button class="btn" id="ws-reset" style="font-size:11px;padding:3px 9px">Reset Ring</button>
        </div>

        ${
          active.mode === "rooms"
            ? `<div style="margin-bottom:12px">
                <div class="muted" style="font-size:10px;font-weight:700;margin-bottom:6px">EDITING ROOM RING</div>
                <select id="ws-ring-sel" class="input-field" style="width:auto">
                  ${EDITABLE_RINGS.map((r) => `<option value="${r.id}" ${r.id === targetRing ? "selected" : ""}>${r.group} — ${r.label}</option>`).join("")}
                </select>
              </div>`
            : ""
        }

        <div style="margin-bottom:14px">
          <div class="muted" style="font-size:10px;font-weight:700;margin-bottom:6px">ACTIVE SLOTS (${currentSlots.length}/10)</div>
          <div style="display:flex;gap:6px;flex-wrap:wrap">
            ${currentSlots
              .map((id) => {
                const label = CATALOG_ENTRIES.find((e) => e.item.id === id)?.item.label ?? id;
                return `<button class="pill active" data-slot="${id}" title="Click to remove">${label} ✕</button>`;
              })
              .join("")}
          </div>
        </div>

        <div style="display:flex;gap:8px;margin-bottom:10px">
          <input id="ws-search" class="input-field" placeholder="Search 100+ formats & tools…" />
        </div>
        <div style="display:flex;gap:5px;flex-wrap:wrap;margin-bottom:10px" id="ws-cats">
          ${CATALOG_CATEGORIES.map((c) => `<button class="pill ${c.id === category ? "active" : ""}" data-cat="${c.id}">${c.label}</button>`).join("")}
        </div>
        <div id="ws-catalog" style="display:grid;grid-template-columns:repeat(auto-fill,minmax(160px,1fr));gap:8px"></div>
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
        return `<button class="btn" data-toggle="${e.item.id}" style="text-align:left;padding:8px 10px;border-color:${on ? "var(--rose)" : "var(--border)"};background:${on ? "rgba(236,78,116,0.16)" : "var(--card)"}">
          <div style="font-weight:700;font-size:12px">${e.item.label} ${on ? "✓" : ""}</div>
          <div class="muted" style="font-size:10.5px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${e.title}</div>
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
  container.querySelector<HTMLButtonElement>("#ws-new")!.onclick = () => {
    const name = prompt("New profile name:");
    if (name && name.trim()) opts.onCreateWorkspace(name.trim());
  };
  const delBtn = container.querySelector<HTMLButtonElement>("#ws-del");
  if (delBtn) delBtn.onclick = () => opts.onDeleteWorkspace(active.id);

  container.querySelectorAll<HTMLButtonElement>("button[data-mode]").forEach((b) => {
    b.onclick = () => opts.onChangeMode(b.dataset.mode as "rooms" | "direct");
  });
  container.querySelector<HTMLButtonElement>("#ws-reset")!.onclick = opts.onResetRing;

  const ringSel = container.querySelector<HTMLSelectElement>("#ws-ring-sel");
  if (ringSel) ringSel.onchange = () => opts.onSelectEditingRing(ringSel.value as RingId);

  container.querySelectorAll<HTMLButtonElement>("button[data-slot]").forEach((b) => {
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

  renderCatalog();
}
