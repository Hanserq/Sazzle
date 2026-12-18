import { invoke } from "@tauri-apps/api/core";
import { emit, listen } from "@tauri-apps/api/event";
import { open } from "@tauri-apps/plugin-dialog";
import { getCurrentWebview } from "@tauri-apps/api/webview";
import type { BootstrapPayload, HistoryEntry, ModuleStatus, UpdateInfo } from "../types";

export async function mountTrayView(root: HTMLElement, boot: BootstrapPayload) {
  let tab: "studio" | "outputs" | "engines" = "studio";
  let history: HistoryEntry[] = boot.history;
  let modules: ModuleStatus[] = boot.modules;
  let orbVisible = true;
  let updateInfo: UpdateInfo | null = null;
  let updating = false;

  function render() {
    root.innerHTML = `
      <div class="tray-shell">
        <div style="display:flex;align-items:center;gap:10px">
          <div style="width:34px;height:34px;border-radius:999px;background:linear-gradient(135deg,#ec4e74,#cd375e);display:flex;align-items:center;justify-content:center;font-weight:800;font-size:14px">S</div>
          <div>
            <div style="display:flex;align-items:center;gap:6px">
              <span style="font-weight:700;font-size:14px">Sazzle</span>
              <span style="font-size:10px;padding:1px 7px;border-radius:999px;background:rgba(244,214,179,0.14);color:var(--gold);font-family:monospace">v${boot.version} · ${boot.os}</span>
            </div>
            <div class="muted" style="font-size:10.5px">${orbVisible ? "Wheel active · Esc to hide" : `Standby · ${boot.settings.globalHotkey}`}</div>
          </div>
          <div class="spacer"></div>
          <button class="btn btn-primary" id="tr-toggle-orb">${orbVisible ? "Hide Orb" : "Show Orb"}</button>
        </div>

        ${
          updateInfo?.updateAvailable
            ? `<div style="display:flex;align-items:center;gap:8px;padding:7px 10px;border-radius:10px;background:rgba(244,214,179,0.12);border:1px solid rgba(244,214,179,0.35)">
                <span style="font-size:11.5px;font-weight:700;color:var(--gold)">v${updateInfo.latestVersion} Ready</span>
                <div class="spacer"></div>
                <button class="btn btn-primary" id="tr-upd-btn" style="padding:3px 9px;font-size:11px" ${updating ? "disabled" : ""}>${updating ? "Updating…" : "Update & Relaunch"}</button>
              </div>`
            : ""
        }

        <div style="display:flex;gap:6px;background:rgba(255,255,255,0.05);padding:4px;border-radius:10px">
          <button class="pill ${tab === "studio" ? "active" : ""}" style="flex:1" data-tab="studio">Studio</button>
          <button class="pill ${tab === "outputs" ? "active" : ""}" style="flex:1" data-tab="outputs">Outputs (${history.length})</button>
          <button class="pill ${tab === "engines" ? "active" : ""}" style="flex:1" data-tab="engines">Engines</button>
        </div>

        <div style="flex:1;overflow-y:auto" id="tr-body"></div>

        <div style="display:flex;align-items:center;gap:6px;border-top:1px solid var(--border);padding-top:8px">
          <button class="btn" id="tr-workshop">Workshop</button>
          <button class="btn" id="tr-settings">Settings</button>
          <button class="btn" id="tr-updates" style="color:var(--gold)">Updates</button>
          <div class="spacer"></div>
          <button class="btn" id="tr-quit" style="color:#f87171">Quit</button>
        </div>
      </div>
    `;

    const bodyEl = root.querySelector<HTMLElement>("#tr-body")!;
    if (tab === "studio") {
      bodyEl.innerHTML = `
        <div class="drop-zone" id="tr-drop">
          <div style="font-weight:700;font-size:13px;margin-bottom:4px">Drop Files Anywhere Here</div>
          <div class="muted">Or pick files to launch the conversion wheel</div>
          <div style="display:flex;gap:8px;justify-content:center;margin-top:12px">
            <button class="btn btn-primary" id="tr-pick">Pick Files…</button>
            <button class="btn" id="tr-grab">Grab Selection</button>
          </div>
        </div>
        <div class="v-card" style="margin-top:10px">
          <div class="v-row">
            <div><div style="font-size:12px;font-weight:600">Active Profile</div><div class="muted">${boot.workspaces.workspaces.find((w) => w.id === boot.workspaces.activeId)?.name ?? "All Rooms"}</div></div>
            <button class="btn" id="tr-open-ws">Edit</button>
          </div>
          <div class="v-row">
            <div><div style="font-size:12px;font-weight:600">Theme</div><div class="muted">${boot.settings.look.themeId}</div></div>
            <button class="btn" id="tr-open-look">Customize</button>
          </div>
        </div>
      `;
      bodyEl.querySelector<HTMLButtonElement>("#tr-pick")!.onclick = async () => {
        const picked = await open({ multiple: true });
        if (!picked) return;
        const paths = Array.isArray(picked) ? picked : [picked];
        await invoke("open_window", { kind: "orb", tab: null });
        await emit("sazzle://selection-picked", paths);
      };
      bodyEl.querySelector<HTMLButtonElement>("#tr-grab")!.onclick = async () => {
        const paths = await invoke<string[]>("grab_os_selection");
        if (paths.length) {
          await invoke("open_window", { kind: "orb", tab: null });
          await emit("sazzle://selection-picked", paths);
        } else {
          alert("Select file(s) in Finder / Explorer first, or click Pick Files.");
        }
      };
      bodyEl.querySelector<HTMLButtonElement>("#tr-open-ws")!.onclick = () => invoke("open_window", { kind: "workshop", tab: null });
      bodyEl.querySelector<HTMLButtonElement>("#tr-open-look")!.onclick = () => invoke("open_window", { kind: "settings", tab: "appearance" });
    } else if (tab === "outputs") {
      bodyEl.innerHTML = history.length
        ? `<div class="v-card">${history
            .map((h) => {
              const first = h.paths[0] ?? "";
              const name = first.split(/[\\/]/).pop() ?? "Output";
              return `<div class="v-row">
                <div style="min-width:0"><div style="font-size:12px;font-weight:600;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${name}</div><div class="muted">${h.target} · ${h.paths.length} item(s)</div></div>
                <button class="btn" data-rev="${first}">Reveal</button>
              </div>`;
            })
            .join("")}</div>
            <button class="btn" id="tr-clr-hist" style="width:100%">Clear History</button>`
        : `<div class="muted" style="text-align:center;padding:30px 0">No conversions yet.</div>`;
      bodyEl.querySelectorAll<HTMLButtonElement>("button[data-rev]").forEach((b) => {
        b.onclick = () => invoke("reveal_in_folder", { path: b.dataset.rev! });
      });
      const clr = bodyEl.querySelector<HTMLButtonElement>("#tr-clr-hist");
      if (clr) clr.onclick = () => invoke("clear_history");
    } else {
      bodyEl.innerHTML = `<div class="v-card">${modules
        .map(
          (m) => `<div class="v-row">
            <div style="min-width:0"><div style="font-size:12px;font-weight:600">${m.name}</div><div class="muted">${m.installed ? "Ready" : `~${m.estimatedMb} MB`}</div></div>
            ${
              m.installed
                ? `<span class="pill mint active" style="font-size:10.5px">Installed</span>`
                : `<button class="btn btn-primary" data-inst="${m.id}">Install</button>`
            }
          </div>`,
        )
        .join("")}</div>`;
      bodyEl.querySelectorAll<HTMLButtonElement>("button[data-inst]").forEach((b) => {
        b.onclick = async () => {
          b.disabled = true;
          b.textContent = "…";
          try {
            await invoke("install_module", { id: b.dataset.inst! });
          } catch (e) {
            alert(String(e));
          }
          modules = await invoke<ModuleStatus[]>("list_modules");
          render();
        };
      });
    }

    root.querySelectorAll<HTMLButtonElement>("[data-tab]").forEach((b) => {
      b.onclick = () => { tab = b.dataset.tab as any; render(); };
    });
    root.querySelector<HTMLButtonElement>("#tr-toggle-orb")!.onclick = async () => {
      orbVisible = !orbVisible;
      await invoke("set_orb_visible", { visible: orbVisible });
      render();
    };
    root.querySelector<HTMLButtonElement>("#tr-workshop")!.onclick = () => invoke("open_window", { kind: "workshop", tab: null });
    root.querySelector<HTMLButtonElement>("#tr-settings")!.onclick = () => invoke("open_window", { kind: "settings", tab: null });
    root.querySelector<HTMLButtonElement>("#tr-updates")!.onclick = () => invoke("open_window", { kind: "settings", tab: "about" });
    root.querySelector<HTMLButtonElement>("#tr-upd-btn")?.addEventListener("click", async () => {
      updating = true;
      render();
      try { await invoke("install_update_and_relaunch"); } catch (e) { updating = false; alert(String(e)); render(); }
    });
    root.querySelector<HTMLButtonElement>("#tr-quit")!.onclick = () => invoke("quit_app");
  }

  getCurrentWebview().onDragDropEvent(async (ev) => {
    if (ev.payload.type === "drop" && ev.payload.paths.length) {
      await invoke("open_window", { kind: "orb", tab: null });
      await emit("sazzle://selection-picked", ev.payload.paths);
    }
  });

  listen<HistoryEntry[]>("sazzle://history-updated", (ev) => { history = ev.payload; render(); });
  listen<ModuleStatus[]>("sazzle://modules-updated", (ev) => { modules = ev.payload; render(); });
  listen<boolean>("sazzle://orb-visibility", (ev) => { orbVisible = ev.payload; render(); });
  listen<UpdateInfo>("sazzle://update-checked", (ev) => { updateInfo = ev.payload; render(); });

  render();
}
