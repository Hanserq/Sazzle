import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { RING_THEMES } from "../themes";
import type { BootstrapPayload, ModuleStatus, StoredSettings } from "../types";

type SectionId = "general" | "appearance" | "presets" | "modules" | "workspaces" | "shortcuts" | "about";

const SECTIONS: Array<{ id: SectionId; label: string; group: string }> = [
  { id: "general", label: "General", group: "Essentials" },
  { id: "appearance", label: "Appearance", group: "Essentials" },
  { id: "presets", label: "Presets", group: "Workflow & AI" },
  { id: "modules", label: "AI & Modules", group: "Workflow & AI" },
  { id: "workspaces", label: "Workspaces", group: "Workflow & AI" },
  { id: "shortcuts", label: "Shortcuts", group: "System" },
  { id: "about", label: "About & MIT", group: "System" },
];

export async function mountSettingsView(root: HTMLElement, boot: BootstrapPayload, initialTab?: string) {
  let settings: StoredSettings = boot.settings;
  let modules: ModuleStatus[] = boot.modules;
  let active: SectionId = (SECTIONS.find((s) => s.id === initialTab)?.id ?? "general") as SectionId;
  let search = "";

  async function save(next: StoredSettings) {
    settings = await invoke<StoredSettings>("save_settings", { next });
  }

  function render() {
    const q = search.trim().toLowerCase();
    const visibleSections = SECTIONS.filter((s) => !q || s.label.toLowerCase().includes(q) || s.group.toLowerCase().includes(q));
    root.innerHTML = `
      <div class="settings-shell">
        <div class="settings-sidebar">
          <input id="st-search" class="input-field" placeholder="Search settings" value="${search}" />
          <div style="flex:1;overflow-y:auto">
            ${["Essentials", "Workflow & AI", "System"]
              .map((g) => {
                const items = visibleSections.filter((s) => s.group === g);
                if (!items.length) return "";
                return `<div style="margin-bottom:12px">
                  <div class="muted" style="font-size:10.5px;font-weight:700;padding:4px 8px">${g}</div>
                  ${items
                    .map(
                      (item) => `<button class="ctx-item" data-sec="${item.id}" style="background:${active === item.id ? "linear-gradient(135deg,var(--rose),var(--crimson))" : "transparent"};font-weight:${active === item.id ? 700 : 500}">${item.label}</button>`,
                    )
                    .join("")}
                </div>`;
              })
              .join("")}
          </div>
          <div class="muted" style="font-size:10.5px;padding:0 6px">${boot.os} · ${boot.arch}</div>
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

    const pane = root.querySelector<HTMLElement>("#st-pane")!;
    if (active === "general") {
      pane.innerHTML = `
        <h2 style="margin:0 0 14px;font-size:17px">General</h2>
        <div class="v-card">
          <label class="v-row"><div><div style="font-weight:600;font-size:13px">Keep Orb Above All Windows</div><div class="muted">Stay floating above Explorer, Finder, and apps</div></div><input type="checkbox" id="g-top" ${settings.keepOnTop ? "checked" : ""}></label>
          <label class="v-row"><div><div style="font-weight:600;font-size:13px">Keep Orb Visible When Idle</div><div class="muted">Do not auto-hide after conversions</div></div><input type="checkbox" id="g-vis" ${settings.keepOrbVisible ? "checked" : ""}></label>
          <label class="v-row"><div><div style="font-weight:600;font-size:13px">Conversion Sounds</div><div class="muted">Play chime when batch finishes</div></div><input type="checkbox" id="g-snd" ${settings.conversionSounds ? "checked" : ""}></label>
        </div>
        <div class="v-card">
          <div class="v-row"><div><div style="font-weight:600;font-size:13px">Local AI Summary Endpoint (Ollama)</div><div class="muted">Optional local LLM for Summary & Q&A; blank uses built-in offline extractive engine</div></div><input id="g-ai-url" class="input-field" style="width:220px" value="${settings.aiEndpoint}"></div>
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
        <h2 style="margin:0 0 14px;font-size:17px">Appearance</h2>
        <div class="v-card" style="padding:14px">
          <div class="muted" style="margin-bottom:10px;font-weight:700">ORB & RING THEME</div>
          <div style="display:flex;gap:8px;flex-wrap:wrap">
            ${RING_THEMES.map((t) => `<button class="pill ${settings.look.themeId === t.id ? "active" : ""}" data-th="${t.id}">${t.name}</button>`).join("")}
            <button class="pill ${settings.look.themeId === "custom" ? "active" : ""}" data-th="custom">Custom</button>
          </div>
        </div>
        <div class="v-card">
          <div class="v-row"><span>Frost Intensity</span><input id="ap-frost" type="range" min="0.05" max="0.7" step="0.01" value="${settings.look.frost}"></div>
          <div class="v-row"><span>Core Darkness</span><input id="ap-dark" type="range" min="0.1" max="0.85" step="0.01" value="${settings.look.darkness}"></div>
        </div>
      `;
      pane.querySelectorAll<HTMLButtonElement>("[data-th]").forEach((b) => {
        b.onclick = async () => { await save({ ...settings, look: { ...settings.look, themeId: b.dataset.th! } }); render(); };
      });
      pane.querySelector<HTMLInputElement>("#ap-frost")!.oninput = (e) => save({ ...settings, look: { ...settings.look, frost: Number((e.target as HTMLInputElement).value) } });
      pane.querySelector<HTMLInputElement>("#ap-dark")!.oninput = (e) => save({ ...settings, look: { ...settings.look, darkness: Number((e.target as HTMLInputElement).value) } });
    } else if (active === "presets") {
      pane.innerHTML = `
        <h2 style="margin:0 0 14px;font-size:17px">Output Presets</h2>
        <div class="v-card">
          <div class="v-row"><span>Default Resize</span><select id="pr-res" class="input-field" style="width:200px">
            <option value="original" ${settings.resizeId === "original" ? "selected" : ""}>Original Size</option>
            <option value="half" ${settings.resizeId === "half" ? "selected" : ""}>50%</option>
            <option value="4k" ${settings.resizeId === "4k" ? "selected" : ""}>Max 3840px (4K)</option>
            <option value="1080p" ${settings.resizeId === "1080p" ? "selected" : ""}>Max 1920px (1080p)</option>
            <option value="720p" ${settings.resizeId === "720p" ? "selected" : ""}>Max 1280px (720p)</option>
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
        <h2 style="margin:0 0 14px;font-size:17px">AI & Media Modules</h2>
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
        <h2 style="margin:0 0 14px;font-size:17px">Workspaces</h2>
        <div class="v-card"><div class="v-row">
          <div><div style="font-weight:600">Customize Rings in Ring Workshop</div><div class="muted">Create profiles, toggle rooms vs direct ring, reorder slots</div></div>
          <button class="btn btn-primary" id="ws-open-btn">Open Workshop</button>
        </div></div>
      `;
      pane.querySelector<HTMLButtonElement>("#ws-open-btn")!.onclick = () => invoke("open_window", { kind: "workshop", tab: null });
    } else if (active === "shortcuts") {
      pane.innerHTML = `
        <h2 style="margin:0 0 14px;font-size:17px">Shortcuts</h2>
        <div class="v-card">
          <div class="v-row"><div><div style="font-weight:600">Summon / Toggle Orb Hotkey</div><div class="muted">Takes effect on next app launch</div></div><input id="sc-hk" class="input-field" style="width:200px" value="${settings.globalHotkey}"></div>
        </div>
      `;
      pane.querySelector<HTMLInputElement>("#sc-hk")!.onchange = (e) => save({ ...settings, globalHotkey: (e.target as HTMLInputElement).value });
    } else {
      pane.innerHTML = `
        <h2 style="margin:0 0 14px;font-size:17px">About Sazzle Desktop</h2>
        <div class="v-card" style="padding:16px;line-height:1.55;font-size:12.5px">
          <div><b>Sazzle Cross-Platform Desktop</b> (${boot.os} / ${boot.arch})</div>
          <div class="muted" style="margin-top:6px">Built with Rust + Tauri v2, inspired by and compatible with flipfile (MIT License). Mirrors the native Apple Silicon Swift Sazzle experience on Windows 10/11/12+, Linux, and Intel/ARM Macs.</div>
        </div>
      `;
    }
  }

  listen<ModuleStatus[]>("sazzle://modules-updated", (ev) => { modules = ev.payload; render(); });
  listen<StoredSettings>("sazzle://settings-updated", (ev) => { settings = ev.payload; });
  render();
}
