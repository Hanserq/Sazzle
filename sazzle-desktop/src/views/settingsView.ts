import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { open as openExternal } from "@tauri-apps/plugin-shell";
import { computeThemeTokens, RING_THEMES } from "../themes";
import type { BootstrapPayload, ModuleStatus, StoredSettings, UpdateInfo } from "../types";

type SectionId = "general" | "appearance" | "presets" | "modules" | "workspaces" | "shortcuts" | "about";

const SECTIONS: Array<{ id: SectionId; label: string; group: string }> = [
  { id: "general", label: "General", group: "Essentials" },
  { id: "appearance", label: "Appearance", group: "Essentials" },
  { id: "presets", label: "Presets", group: "Workflow & AI" },
  { id: "modules", label: "AI & Modules", group: "Workflow & AI" },
  { id: "workspaces", label: "Workspaces", group: "Workflow & AI" },
  { id: "shortcuts", label: "Shortcuts", group: "System" },
  { id: "about", label: "Updates & About", group: "System" },
];

function toggleHtml(id: string, title: string, subtitle: string, checked: boolean) {
  return `<div class="v-row">
    <div style="flex:1">
      <div style="font-weight:600;font-size:13px">${title}</div>
      <div class="muted">${subtitle}</div>
    </div>
    <label class="sz-switch">
      <input type="checkbox" id="${id}" ${checked ? "checked" : ""} />
      <span class="sz-switch-track"></span>
    </label>
  </div>`;
}

export async function mountSettingsView(root: HTMLElement, boot: BootstrapPayload, initialTab?: string) {
  let settings: StoredSettings = boot.settings;
  let modules: ModuleStatus[] = boot.modules;
  let active: SectionId = (SECTIONS.find((s) => s.id === initialTab)?.id ?? "general") as SectionId;
  let search = "";
  let updateState: "idle" | "checking" | "downloading" | "installing" | "error" = "idle";
  let updateProgress = 0;
  let updateError = "";
  let updateInfo: UpdateInfo | null = null;

  async function save(next: StoredSettings) {
    settings = await invoke<StoredSettings>("save_settings", { next });
  }

  async function checkUpdates() {
    updateState = "checking";
    updateError = "";
    render();
    try {
      updateInfo = await invoke<UpdateInfo>("check_for_updates");
      updateState = "idle";
    } catch (err) {
      updateState = "error";
      updateError = String(err);
    }
    render();
  }

  async function installUpdate() {
    if (updateInfo && !updateInfo.downloadUrl) {
      await openExternal(updateInfo.releaseUrl);
      return;
    }
    updateState = "downloading";
    updateProgress = 0;
    updateError = "";
    render();
    try {
      await invoke("install_update_and_relaunch");
      updateState = "installing";
    } catch (err) {
      updateState = "error";
      updateError = String(err);
    }
    render();
  }

  function updateStatusSummary(): string {
    if (updateState === "checking") return "Checking GitHub Releases…";
    if (updateState === "downloading") return `Downloading release (${Math.round(updateProgress * 100)}%)…`;
    if (updateState === "installing") return "Installing update & relaunching…";
    if (updateState === "error") return `Update check failed: ${updateError}`;
    if (updateInfo) {
      return updateInfo.updateAvailable
        ? `Update v${updateInfo.latestVersion} available (${updateInfo.assetName ?? "GitHub Release"})`
        : `You're up to date (v${updateInfo.currentVersion})`;
    }
    return `Current version v${boot.version} · Checks GitHub Releases`;
  }

  function render() {
    const q = search.trim().toLowerCase();
    const visibleSections = SECTIONS.filter(
      (s) => !q || s.label.toLowerCase().includes(q) || s.group.toLowerCase().includes(q),
    );
    root.innerHTML = `
      <div class="settings-shell">
        <div class="settings-sidebar">
          <input id="st-search" class="input-field" placeholder="Search settings…" value="${search}" />
          <div style="flex:1;overflow-y:auto">
            ${["Essentials", "Workflow & AI", "System"]
              .map((g) => {
                const items = visibleSections.filter((s) => s.group === g);
                if (!items.length) return "";
                return `<div style="margin-bottom:12px">
                  <div class="muted" style="font-size:10px;font-weight:700;letter-spacing:0.6px;padding:4px 8px;text-transform:uppercase">${g}</div>
                  ${items
                    .map(
                      (item) => `<button class="ctx-item" data-sec="${item.id}" style="background:${active === item.id ? "linear-gradient(135deg,var(--rose),var(--crimson))" : "transparent"};font-weight:${active === item.id ? 700 : 500}">${item.label}</button>`,
                    )
                    .join("")}
                </div>`;
              })
              .join("")}
          </div>
          <div class="st-sidebar-upd">
            <div style="display:flex;align-items:center;justify-content:space-between;font-size:11px;margin-bottom:6px">
              <span style="font-family:monospace;font-weight:700">v${boot.version}</span>
              <span class="muted">${boot.os} · ${boot.arch}</span>
            </div>
            <button class="btn ${updateInfo?.updateAvailable ? "btn-primary" : ""}" id="st-side-upd" style="width:100%;font-size:11px">
              ${updateInfo?.updateAvailable ? `Update v${updateInfo.latestVersion}` : "Check for Updates"}
            </button>
          </div>
        </div>
        <div class="settings-main" id="st-pane"></div>
      </div>
    `;

    root.querySelector<HTMLInputElement>("#st-search")!.oninput = (e) => {
      search = (e.target as HTMLInputElement).value;
      render();
    };
    root.querySelectorAll<HTMLButtonElement>("[data-sec]").forEach((b) => {
      b.onclick = () => { active = b.dataset.sec as SectionId; render(); };
    });
    root.querySelector<HTMLButtonElement>("#st-side-upd")!.onclick = () => {
      active = "about";
      void checkUpdates();
    };

    const pane = root.querySelector<HTMLElement>("#st-pane")!;
    if (active === "general") {
      pane.innerHTML = `
        <h2 style="margin:0 0 14px;font-size:18px">General</h2>
        <div class="v-card">
          ${toggleHtml("g-top", "Keep Orb Above All Windows", "Stay floating above Explorer, Finder, and apps", settings.keepOnTop)}
          ${toggleHtml("g-vis", "Keep Orb Visible When Idle", "Do not auto-hide back to the system tray after batches", settings.keepOrbVisible)}
          ${toggleHtml("g-snd", "Conversion Sounds", "Play a chime when file conversions finish", settings.conversionSounds)}
        </div>
        <div class="v-card">
          <div class="v-row"><div><div style="font-weight:600;font-size:13px">Local AI Summary Endpoint (Ollama)</div><div class="muted">Optional local LLM for Summary & Q&A; blank uses built-in offline engine</div></div><input id="g-ai-url" class="input-field" style="width:220px" value="${settings.aiEndpoint}"></div>
          <div class="v-row"><div><div style="font-weight:600;font-size:13px">AI Model Name</div></div><input id="g-ai-mod" class="input-field" style="width:220px" value="${settings.aiModel}"></div>
        </div>
      `;
      pane.querySelector<HTMLInputElement>("#g-top")!.onchange = (e) => save({ ...settings, keepOnTop: (e.target as HTMLInputElement).checked });
      pane.querySelector<HTMLInputElement>("#g-vis")!.onchange = (e) => save({ ...settings, keepOrbVisible: (e.target as HTMLInputElement).checked });
      pane.querySelector<HTMLInputElement>("#g-snd")!.onchange = (e) => save({ ...settings, conversionSounds: (e.target as HTMLInputElement).checked });
      pane.querySelector<HTMLInputElement>("#g-ai-url")!.onchange = (e) => save({ ...settings, aiEndpoint: (e.target as HTMLInputElement).value });
      pane.querySelector<HTMLInputElement>("#g-ai-mod")!.onchange = (e) => save({ ...settings, aiModel: (e.target as HTMLInputElement).value });
    } else if (active === "appearance") {
      pane.innerHTML = `
        <h2 style="margin:0 0 14px;font-size:18px">Appearance</h2>
        <div class="v-card" style="padding:14px">
          <div class="muted" style="margin-bottom:10px;font-weight:700;font-size:10.5px;letter-spacing:0.6px">ORB & RING THEME</div>
          <div style="display:grid;grid-template-columns:repeat(auto-fill,minmax(122px,1fr));gap:8px">
            ${RING_THEMES.map((t) => {
              const tok = computeThemeTokens({ ...settings.look, themeId: t.id });
              const sel = settings.look.themeId === t.id;
              return `<button class="ws-theme-card ${sel ? "is-active" : ""}" data-th="${t.id}">
                <div style="height:42px;border-radius:7px;background:${tok.tintCss};border:1px solid ${tok.accentCss};display:flex;align-items:center;justify-content:center;gap:6px">
                  <span style="width:16px;height:16px;border-radius:50%;border:2px solid ${tok.accentCss};display:inline-block"></span>
                  <span style="width:20px;height:5px;border-radius:3px;background:${tok.accentCss};display:inline-block"></span>
                </div>
                <span style="font-size:11px;font-weight:${sel ? 700 : 500};margin-top:5px">${t.name}</span>
              </button>`;
            }).join("")}
          </div>
        </div>
        <div class="v-card">
          <div class="v-row"><span>Frost Intensity</span><div style="display:flex;align-items:center;gap:10px"><input id="ap-frost" type="range" min="0.05" max="0.7" step="0.01" value="${settings.look.frost}" style="accent-color:var(--rose)"><span class="muted" style="width:36px">${Math.round(settings.look.frost * 100)}%</span></div></div>
          <div class="v-row"><span>Core Darkness</span><div style="display:flex;align-items:center;gap:10px"><input id="ap-dark" type="range" min="0.1" max="0.85" step="0.01" value="${settings.look.darkness}" style="accent-color:var(--gold)"><span class="muted" style="width:36px">${Math.round(settings.look.darkness * 100)}%</span></div></div>
        </div>
      `;
      pane.querySelectorAll<HTMLButtonElement>("[data-th]").forEach((b) => {
        b.onclick = async () => { await save({ ...settings, look: { ...settings.look, themeId: b.dataset.th! } }); render(); };
      });
      pane.querySelector<HTMLInputElement>("#ap-frost")!.oninput = (e) => save({ ...settings, look: { ...settings.look, frost: Number((e.target as HTMLInputElement).value) } });
      pane.querySelector<HTMLInputElement>("#ap-dark")!.oninput = (e) => save({ ...settings, look: { ...settings.look, darkness: Number((e.target as HTMLInputElement).value) } });
    } else if (active === "presets") {
      pane.innerHTML = `
        <h2 style="margin:0 0 14px;font-size:18px">Output Presets</h2>
        <div class="v-card">
          <div class="v-row"><span>Default Resize</span><select id="pr-res" class="input-field" style="width:200px">
            <option value="original" ${settings.resizeId === "original" ? "selected" : ""}>Original Size</option>
            <option value="half" ${settings.resizeId === "half" ? "selected" : ""}>50%</option>
            <option value="4k" ${settings.resizeId === "4k" ? "selected" : ""}>Max 3840px (4K)</option>
            <option value="1080p" ${settings.resizeId === "1080p" ? "selected" : ""}>Max 1920px (1080p)</option>
            <option value="720p" ${settings.resizeId === "720p" ? "selected" : ""}>Max 1280px (HD)</option>
            <option value="800" ${settings.resizeId === "800" ? "selected" : ""}>Max 800px</option>
          </select></div>
          <div class="v-row"><span>Default Quality</span><select id="pr-qual" class="input-field" style="width:200px">
            <option value="best" ${settings.qualityId === "best" ? "selected" : ""}>Best (95%)</option>
            <option value="high" ${settings.qualityId === "high" ? "selected" : ""}>High (90%)</option>
            <option value="balanced" ${settings.qualityId === "balanced" ? "selected" : ""}>Balanced (80%)</option>
            <option value="small" ${settings.qualityId === "small" ? "selected" : ""}>Smaller (65%)</option>
          </select></div>
        </div>
      `;
      pane.querySelector<HTMLSelectElement>("#pr-res")!.onchange = (e) => save({ ...settings, resizeId: (e.target as HTMLSelectElement).value });
      pane.querySelector<HTMLSelectElement>("#pr-qual")!.onchange = (e) => save({ ...settings, qualityId: (e.target as HTMLSelectElement).value });
    } else if (active === "modules") {
      pane.innerHTML = `
        <h2 style="margin:0 0 14px;font-size:18px">AI & Media Modules</h2>
        <div class="v-card">${modules
          .map(
            (m) => `<div class="v-row">
              <div style="flex:1">
                <div style="font-weight:600;font-size:13px">${m.name}</div>
                <div class="muted">${m.subtitle}</div>
                ${m.binaryPath ? `<div class="muted" style="font-family:monospace;font-size:10.5px;margin-top:2px">${m.binaryPath}</div>` : ""}
              </div>
              ${
                m.installed
                  ? `<button class="btn" data-rm="${m.id}" style="color:#f87171">Remove</button>`
                  : `<button class="btn btn-primary" data-dl="${m.id}">Download (~${m.estimatedMb} MB)</button>`
              }
            </div>`,
          )
          .join("")}</div>
      `;
      pane.querySelectorAll<HTMLButtonElement>("[data-dl]").forEach((b) => {
        b.onclick = async () => {
          b.disabled = true;
          b.textContent = "Downloading…";
          try { await invoke("install_module", { id: b.dataset.dl! }); } catch (e) { alert(String(e)); }
          modules = await invoke<ModuleStatus[]>("list_modules");
          render();
        };
      });
      pane.querySelectorAll<HTMLButtonElement>("[data-rm]").forEach((b) => {
        b.onclick = async () => {
          modules = await invoke<ModuleStatus[]>("remove_module", { id: b.dataset.rm! });
          render();
        };
      });
    } else if (active === "workspaces") {
      pane.innerHTML = `
        <h2 style="margin:0 0 14px;font-size:18px">Workspaces</h2>
        <div class="v-card"><div class="v-row">
          <div><div style="font-weight:600">Customize Rings in Ring Workshop</div><div class="muted">Create profiles, toggle rooms vs direct ring, reorder slices</div></div>
          <button class="btn btn-primary" id="ws-open-btn">Open Workshop</button>
        </div></div>
      `;
      pane.querySelector<HTMLButtonElement>("#ws-open-btn")!.onclick = () => invoke("open_window", { kind: "workshop", tab: null });
    } else if (active === "shortcuts") {
      pane.innerHTML = `
        <h2 style="margin:0 0 14px;font-size:18px">Shortcuts</h2>
        <div class="v-card">
          <div class="v-row"><div><div style="font-weight:600">Summon / Toggle Orb Hotkey</div><div class="muted">Takes effect on next app launch</div></div><input id="sc-hk" class="input-field" style="width:200px" value="${settings.globalHotkey}"></div>
        </div>
      `;
      pane.querySelector<HTMLInputElement>("#sc-hk")!.onchange = (e) => save({ ...settings, globalHotkey: (e.target as HTMLInputElement).value });
    } else {
      pane.innerHTML = `
        <h2 style="margin:0 0 14px;font-size:18px">Updates & About Sazzle</h2>
        <div class="v-card" style="padding:14px;display:flex;align-items:center;gap:12px">
          <div style="width:40px;height:40px;border-radius:11px;background:linear-gradient(135deg,var(--rose),var(--crimson));display:flex;align-items:center;justify-content:center;font-weight:800;font-size:16px">S</div>
          <div>
            <div style="font-weight:700;font-size:14.5px">Sazzle v${boot.version} (${boot.os} · ${boot.arch})</div>
            <div class="muted">100% local Rust + Tauri v2 desktop conversion orb & studios · MIT License</div>
          </div>
        </div>
        <div class="v-card">
          ${toggleHtml("up-auto-chk", "Check for updates automatically", "Checks GitHub Releases on launch when enabled", settings.autoCheckUpdates)}
          ${toggleHtml("up-auto-inst", "Auto-download, install & relaunch when idle", "Downloads matching platform release silently and restarts Sazzle", settings.autoInstallUpdates)}
          <div class="v-row" style="flex-direction:column;align-items:stretch;gap:8px">
            <div style="display:flex;align-items:center;gap:10px">
              <div style="flex:1;font-size:12px;color:${updateInfo?.updateAvailable ? "var(--blush)" : "var(--muted)"}">${updateStatusSummary()}</div>
              ${updateInfo?.updateAvailable ? `<button class="btn btn-primary" id="up-install">${updateState === "downloading" ? `${Math.round(updateProgress * 100)}%` : "Update & Relaunch"}</button>` : ""}
              <button class="btn" id="up-check" ${updateState === "checking" ? "disabled" : ""}>${updateState === "checking" ? "Checking…" : "Check Now"}</button>
            </div>
            ${updateState === "downloading" ? `<div class="up-prog-track"><div class="up-prog-fill" style="width:${Math.round(updateProgress * 100)}%"></div></div>` : ""}
          </div>
        </div>
        <div class="v-card">
          <div class="v-row">
            <div><div style="font-weight:600;font-size:13px">Application Package & Lifecycle</div><div class="muted">Open install folder or cleanly relaunch Sazzle anytime</div></div>
            <div style="display:flex;gap:8px">
              <button class="btn" id="up-reveal">Reveal</button>
              <button class="btn btn-primary" id="up-relaunch">Relaunch</button>
            </div>
          </div>
        </div>
      `;
      pane.querySelector<HTMLInputElement>("#up-auto-chk")!.onchange = (e) => save({ ...settings, autoCheckUpdates: (e.target as HTMLInputElement).checked });
      pane.querySelector<HTMLInputElement>("#up-auto-inst")!.onchange = (e) => save({ ...settings, autoInstallUpdates: (e.target as HTMLInputElement).checked });
      pane.querySelector<HTMLButtonElement>("#up-check")!.onclick = () => void checkUpdates();
      pane.querySelector<HTMLButtonElement>("#up-install")?.addEventListener("click", () => void installUpdate());
      pane.querySelector<HTMLButtonElement>("#up-reveal")!.onclick = () => void invoke("reveal_app_location");
      pane.querySelector<HTMLButtonElement>("#up-relaunch")!.onclick = () => void invoke("relaunch_app");
    }
  }

  listen<string>("sazzle://settings-tab", (ev) => {
    const match = SECTIONS.find((s) => s.id === ev.payload);
    if (match) {
      active = match.id;
      if (active === "about") {
        void checkUpdates();
      } else {
        render();
      }
    }
  });
  listen<UpdateInfo>("sazzle://update-checked", (ev) => {
    updateInfo = ev.payload;
    render();
  });
  listen<number>("sazzle://update-progress", (ev) => {
    updateProgress = ev.payload;
    if (updateState === "downloading") render();
  });
  listen<ModuleStatus[]>("sazzle://modules-updated", (ev) => { modules = ev.payload; render(); });
  listen<StoredSettings>("sazzle://settings-updated", (ev) => { settings = ev.payload; });

  if (active === "about") {
    void checkUpdates();
  } else {
    render();
  }
}
