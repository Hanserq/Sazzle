pub mod engines;
pub mod models;
pub mod modules;
pub mod settings;

use engines::unique_file;
use models::{
    BatchResult, BootstrapPayload, CompressEstimate, ConversionRequest, HistoryEntry, ModuleStatus,
    PhotoEditsPayload, StoredSettings, SummaryResponse, WorkspacesState,
};
use std::collections::HashMap;
use std::fs;
use std::path::Path;
use std::process::Command;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use tauri::image::Image as TauriImage;
use tauri::menu::{Menu, MenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Emitter, LogicalSize, Manager, PhysicalPosition, State, WebviewUrl, WebviewWindowBuilder};
use tauri_plugin_global_shortcut::{GlobalShortcutExt, ShortcutState};

pub struct AppState {
    pub cancellations: Mutex<HashMap<String, Arc<AtomicBool>>>,
}

impl Default for AppState {
    fn default() -> Self {
        Self {
            cancellations: Mutex::new(HashMap::new()),
        }
    }
}

#[tauri::command]
fn get_bootstrap() -> BootstrapPayload {
    BootstrapPayload {
        os: std::env::consts::OS.to_string(),
        arch: std::env::consts::ARCH.to_string(),
        settings: settings::load_settings(),
        workspaces: settings::load_workspaces(),
        history: settings::load_history(),
        modules: modules::list_modules(),
        downloads_dir: settings::downloads_dir().to_string_lossy().to_string(),
    }
}

#[tauri::command]
fn save_settings(app: AppHandle, next: StoredSettings) -> Result<StoredSettings, String> {
    settings::save_settings(&next)?;
    if let Some(orb) = app.get_webview_window("orb") {
        let _ = orb.set_always_on_top(next.keep_on_top);
    }
    let _ = app.emit("sazzle://settings-updated", &next);
    Ok(next)
}

#[tauri::command]
fn save_workspaces(app: AppHandle, next: WorkspacesState) -> Result<WorkspacesState, String> {
    settings::save_workspaces(&next)?;
    let _ = app.emit("sazzle://workspaces-updated", &next);
    Ok(next)
}

#[tauri::command]
async fn run_conversion(
    app: AppHandle,
    state: State<'_, AppState>,
    req: ConversionRequest,
) -> Result<BatchResult, String> {
    let cancel = Arc::new(AtomicBool::new(false));
    {
        let mut map = state.cancellations.lock().map_err(|e| e.to_string())?;
        map.insert(req.job_id.clone(), cancel.clone());
    }
    let target_copy = req.target.clone();
    let job_id_copy = req.job_id.clone();
    let result = engines::run_batch(app.clone(), req, cancel).await;
    if let Ok(mut map) = state.cancellations.lock() {
        map.remove(&job_id_copy);
    }
    if !result.outputs.is_empty() {
        let history = settings::record_history(&result.outputs, &target_copy);
        let _ = app.emit("sazzle://history-updated", history);
    }
    Ok(result)
}

#[tauri::command]
fn cancel_conversion(state: State<'_, AppState>, job_id: String) -> Result<(), String> {
    if let Ok(map) = state.cancellations.lock() {
        if let Some(flag) = map.get(&job_id) {
            flag.store(true, Ordering::Relaxed);
        }
    }
    Ok(())
}

#[tauri::command]
fn estimate_compression(paths: Vec<String>) -> Vec<CompressEstimate> {
    engines::image_engine::estimate_levels(&paths)
}

#[tauri::command]
async fn apply_photo_edits(app: AppHandle, payload: PhotoEditsPayload) -> Result<String, String> {
    let out = tokio::task::spawn_blocking(move || engines::image_engine::apply_photo_edits(&payload))
        .await
        .map_err(|e| e.to_string())??;
    let out_str = out.to_string_lossy().to_string();
    let history = settings::record_history(&[out_str.clone()], "photo-edit");
    let _ = app.emit("sazzle://history-updated", history);
    Ok(out_str)
}

#[tauri::command]
fn read_file_base64(path: String) -> Result<String, String> {
    let bytes = fs::read(&path).map_err(|e| e.to_string())?;
    Ok(base64::Engine::encode(&base64::engine::general_purpose::STANDARD, bytes))
}

#[tauri::command]
fn save_binary_output(
    app: AppHandle,
    source_path: String,
    data_base64: String,
    to_downloads: bool,
    suffix: String,
    ext: String,
    target_tag: String,
) -> Result<String, String> {
    let bytes = base64::Engine::decode(&base64::engine::general_purpose::STANDARD, data_base64)
        .map_err(|e| e.to_string())?;
    let src = Path::new(&source_path);
    let out_dir = if to_downloads {
        Some(settings::downloads_dir())
    } else {
        None
    };
    let out = unique_file(src, out_dir.as_deref(), &suffix, &ext);
    fs::write(&out, bytes).map_err(|e| e.to_string())?;
    let out_str = out.to_string_lossy().to_string();
    let history = settings::record_history(&[out_str.clone()], &target_tag);
    let _ = app.emit("sazzle://history-updated", history);
    Ok(out_str)
}

#[tauri::command]
fn save_text_output(
    app: AppHandle,
    source_path: String,
    text: String,
    to_downloads: bool,
    suffix: String,
    ext: String,
) -> Result<String, String> {
    let src = Path::new(&source_path);
    let out_dir = if to_downloads {
        Some(settings::downloads_dir())
    } else {
        None
    };
    let out = unique_file(src, out_dir.as_deref(), &suffix, &ext);
    fs::write(&out, text.as_bytes()).map_err(|e| e.to_string())?;
    let out_str = out.to_string_lossy().to_string();
    let history = settings::record_history(&[out_str.clone()], "ai-summary");
    let _ = app.emit("sazzle://history-updated", history);
    Ok(out_str)
}

#[tauri::command]
async fn summarize_file(
    path: String,
    client_text: Option<String>,
    page_count: Option<usize>,
) -> Result<SummaryResponse, String> {
    engines::summary_engine::summarize_file(&path, client_text, page_count).await
}

#[tauri::command]
async fn ask_summary_question(raw_text: String, question: String) -> String {
    engines::summary_engine::answer_question(&raw_text, &question).await
}

#[tauri::command]
fn list_modules() -> Vec<ModuleStatus> {
    modules::list_modules()
}

#[tauri::command]
async fn install_module(app: AppHandle, id: String) -> Result<ModuleStatus, String> {
    let status = modules::install_module(&id).await?;
    let _ = app.emit("sazzle://modules-updated", modules::list_modules());
    Ok(status)
}

#[tauri::command]
fn remove_module(app: AppHandle, id: String) -> Result<Vec<ModuleStatus>, String> {
    modules::remove_module(&id)?;
    let list = modules::list_modules();
    let _ = app.emit("sazzle://modules-updated", &list);
    Ok(list)
}

#[tauri::command]
fn clear_history(app: AppHandle) -> Result<Vec<HistoryEntry>, String> {
    let path = settings::app_support_dir().join("history.json");
    let _ = fs::remove_file(path);
    let empty: Vec<HistoryEntry> = Vec::new();
    let _ = app.emit("sazzle://history-updated", &empty);
    Ok(empty)
}

#[tauri::command]
fn reveal_in_folder(path: String) -> Result<(), String> {
    let target = Path::new(&path);
    #[cfg(target_os = "windows")]
    {
        Command::new("explorer")
            .arg(format!("/select,{}", target.display()))
            .spawn()
            .map_err(|e| e.to_string())?;
        return Ok(());
    }
    #[cfg(target_os = "macos")]
    {
        Command::new("open")
            .arg("-R")
            .arg(target)
            .spawn()
            .map_err(|e| e.to_string())?;
        return Ok(());
    }
    #[cfg(all(unix, not(target_os = "macos")))]
    {
        let dir = if target.is_dir() {
            target
        } else {
            target.parent().unwrap_or_else(|| Path::new("/"))
        };
        Command::new("xdg-open")
            .arg(dir)
            .spawn()
            .map_err(|e| e.to_string())?;
        return Ok(());
    }
}

#[tauri::command]
fn resize_orb_window(app: AppHandle, width: f64, height: f64) -> Result<(), String> {
    if let Some(win) = app.get_webview_window("orb") {
        let old_pos = win.outer_position().ok();
        let old_size = win.outer_size().ok();
        let scale = win.scale_factor().unwrap_or(1.0);
        win.set_size(LogicalSize::new(width, height))
            .map_err(|e| e.to_string())?;
        if let (Some(pos), Some(sz)) = (old_pos, old_size) {
            let new_w = (width * scale).round() as i32;
            let new_h = (height * scale).round() as i32;
            let cx = pos.x + (sz.width as i32) / 2;
            let cy = pos.y + (sz.height as i32) / 2;
            let _ = win.set_position(PhysicalPosition::new(
                (cx - new_w / 2).max(20),
                (cy - new_h / 2).max(20),
            ));
        }
    }
    Ok(())
}

#[tauri::command]
fn set_orb_visible(app: AppHandle, visible: bool) -> Result<(), String> {
    if let Some(win) = app.get_webview_window("orb") {
        if visible {
            let _ = win.show();
            let _ = win.set_focus();
        } else {
            let _ = win.hide();
        }
        let _ = app.emit("sazzle://orb-visibility", visible);
    }
    Ok(())
}

#[tauri::command]
fn open_window(app: AppHandle, kind: String, tab: Option<String>) -> Result<(), String> {
    match kind.as_str() {
        "orb" => {
            set_orb_visible(app, true)?;
        }
        "workshop" => {
            set_orb_visible(app.clone(), true)?;
            let _ = app.emit("sazzle://open-workshop", true);
        }
        "tray" => {
            if let Some(w) = app.get_webview_window("tray") {
                if w.is_visible().unwrap_or(false) {
                    let _ = w.hide();
                } else {
                    let _ = w.show();
                    let _ = w.set_focus();
                }
                return Ok(());
            }
            let w = WebviewWindowBuilder::new(&app, "tray", WebviewUrl::App("index.html?view=tray".into()))
                .title("Sazzle Command Center")
                .inner_size(392.0, 444.0)
                .resizable(false)
                .decorations(false)
                .transparent(true)
                .always_on_top(true)
                .center()
                .build()
                .map_err(|e| e.to_string())?;
            let _ = w.set_focus();
        }
        "settings" => {
            if let Some(w) = app.get_webview_window("settings") {
                let _ = w.show();
                let _ = w.set_focus();
                if let Some(t) = tab {
                    let _ = app.emit("sazzle://settings-tab", t);
                }
                return Ok(());
            }
            let url = match tab {
                Some(t) => format!("index.html?view=settings&tab={t}"),
                None => "index.html?view=settings".to_string(),
            };
            let w = WebviewWindowBuilder::new(&app, "settings", WebviewUrl::App(url.into()))
                .title("Sazzle Settings & Modules")
                .inner_size(790.0, 560.0)
                .min_inner_size(680.0, 480.0)
                .resizable(true)
                .center()
                .build()
                .map_err(|e| e.to_string())?;
            let _ = w.set_focus();
        }
        _ => {}
    }
    Ok(())
}

#[tauri::command]
fn grab_os_selection() -> Vec<String> {
    #[cfg(target_os = "macos")]
    {
        let script = r#"tell application "Finder"
            set out to ""
            repeat with f in (get selection)
                try
                    set out to out & POSIX path of (f as alias) & linefeed
                end try
            end repeat
            return out
        end tell"#;
        if let Ok(out) = Command::new("/usr/bin/osascript").args(["-e", script]).output() {
            if out.status.success() {
                return String::from_utf8_lossy(&out.stdout)
                    .lines()
                    .map(|l| l.trim().trim_end_matches('/').to_string())
                    .filter(|l| !l.is_empty() && Path::new(l).exists())
                    .collect();
            }
        }
    }
    #[cfg(target_os = "windows")]
    {
        let ps = r#"$shell = New-Object -ComObject Shell.Application; foreach ($w in $shell.Windows()) { try { foreach ($i in $w.Document.SelectedItems()) { $i.Path } } catch {} }"#;
        if let Ok(out) = Command::new("powershell")
            .args(["-NoProfile", "-Command", ps])
            .output()
        {
            if out.status.success() {
                return String::from_utf8_lossy(&out.stdout)
                    .lines()
                    .map(|l| l.trim().to_string())
                    .filter(|l| !l.is_empty() && Path::new(l).exists())
                    .collect();
            }
        }
    }
    Vec::new()
}

#[tauri::command]
fn quit_app(app: AppHandle) {
    app.exit(0);
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .manage(AppState::default())
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_shell::init())
        .plugin(
            tauri_plugin_global_shortcut::Builder::new()
                .with_handler(|app, _shortcut, event| {
                    if event.state() == ShortcutState::Pressed {
                        if let Some(orb) = app.get_webview_window("orb") {
                            let vis = orb.is_visible().unwrap_or(false);
                            if vis {
                                let _ = orb.hide();
                                let _ = app.emit("sazzle://orb-visibility", false);
                            } else {
                                let _ = orb.show();
                                let _ = orb.set_focus();
                                let _ = app.emit("sazzle://orb-visibility", true);
                                let selected = grab_os_selection();
                                if !selected.is_empty() {
                                    let _ = app.emit("sazzle://selection-picked", selected);
                                }
                            }
                        }
                    }
                })
                .build(),
        )
        .setup(|app| {
            let settings = settings::load_settings();
            if let Some(orb) = app.get_webview_window("orb") {
                let _ = orb.set_always_on_top(settings.keep_on_top);
            }
            let _ = app.global_shortcut().register(settings.global_hotkey.as_str());

            let show_item = MenuItem::with_id(app, "toggle-orb", "Show / Hide Orb", true, None::<&str>)?;
            let cmd_item = MenuItem::with_id(app, "open-tray", "Command Center", true, None::<&str>)?;
            let workshop_item = MenuItem::with_id(app, "open-workshop", "Ring Workshop", true, None::<&str>)?;
            let settings_item = MenuItem::with_id(app, "open-settings", "Settings & Modules", true, None::<&str>)?;
            let quit_item = MenuItem::with_id(app, "quit", "Quit Sazzle", true, None::<&str>)?;
            let menu = Menu::with_items(
                app,
                &[&show_item, &cmd_item, &workshop_item, &settings_item, &quit_item],
            )?;

            let tray_png = include_bytes!("../icons/tray.png");
            let tray_img = TauriImage::from_bytes(tray_png)?;
            TrayIconBuilder::with_id("sazzle-tray")
                .icon(tray_img)
                .tooltip("Sazzle — Drop or click to convert")
                .menu(&menu)
                .show_menu_on_left_click(false)
                .on_menu_event(|app, event| match event.id.as_ref() {
                    "toggle-orb" => {
                        if let Some(orb) = app.get_webview_window("orb") {
                            let vis = orb.is_visible().unwrap_or(false);
                            let _ = set_orb_visible(app.clone(), !vis);
                        }
                    }
                    "open-tray" => {
                        let _ = open_window(app.clone(), "tray".to_string(), None);
                    }
                    "open-workshop" => {
                        let _ = open_window(app.clone(), "workshop".to_string(), None);
                    }
                    "open-settings" => {
                        let _ = open_window(app.clone(), "settings".to_string(), None);
                    }
                    "quit" => {
                        app.exit(0);
                    }
                    _ => {}
                })
                .on_tray_icon_event(|tray, event| {
                    if let TrayIconEvent::Click {
                        button: MouseButton::Left,
                        button_state: MouseButtonState::Up,
                        ..
                    } = event
                    {
                        let _ = open_window(tray.app_handle().clone(), "tray".to_string(), None);
                    }
                })
                .build(app)?;

            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            get_bootstrap,
            save_settings,
            save_workspaces,
            run_conversion,
            cancel_conversion,
            estimate_compression,
            apply_photo_edits,
            read_file_base64,
            save_binary_output,
            save_text_output,
            summarize_file,
            ask_summary_question,
            list_modules,
            install_module,
            remove_module,
            clear_history,
            reveal_in_folder,
            resize_orb_window,
            set_orb_visible,
            open_window,
            grab_os_selection,
            quit_app,
        ])
        .run(tauri::generate_context!())
        .expect("error while running Sazzle Desktop");
}

#[cfg(test)]
mod tests {
    use super::*;
    use engines::{archive_engine, image_engine, office_engine, ConversionOptions, ResizeRule};
    use image::{DynamicImage, RgbaImage};

    #[test]
    fn converts_png_to_jpg_and_ico_and_icns() {
        let tmp = std::env::temp_dir().join(format!("sazzle-test-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&tmp).unwrap();
        let src = tmp.join("sample.png");
        let img = DynamicImage::ImageRgba8(RgbaImage::from_pixel(64, 64, image::Rgba([236, 78, 116, 255])));
        img.save(&src).unwrap();

        let opts = ConversionOptions {
            resize: ResizeRule::Original,
            quality: 90,
        };
        let (jpg, _) = image_engine::convert(&src, "jpg", Some(&tmp), "converted", &opts).unwrap();
        assert!(jpg.is_file());
        let (ico, _) = image_engine::convert(&src, "ico", Some(&tmp), "converted", &opts).unwrap();
        assert!(ico.is_file());
        let (icns, _) = image_engine::convert(&src, "icns", Some(&tmp), "converted", &opts).unwrap();
        assert!(icns.is_file());
        let _ = fs::remove_dir_all(&tmp);
    }

    #[test]
    fn packs_and_extracts_zip_and_converts_tabular() {
        let tmp = std::env::temp_dir().join(format!("sazzle-arch-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&tmp).unwrap();
        let csv_path = tmp.join("data.csv");
        fs::write(&csv_path, "name,score\nalice,98\nbob,91\n").unwrap();

        let opts = ConversionOptions {
            resize: ResizeRule::Original,
            quality: 90,
        };
        let (json_out, _) = office_engine::convert(&csv_path, "json", Some(&tmp), &opts).unwrap();
        assert!(fs::read_to_string(&json_out).unwrap().contains("alice"));
        let (pdf_out, _) = office_engine::convert(&csv_path, "pdf", Some(&tmp), &opts).unwrap();
        assert!(fs::read(&pdf_out).unwrap().starts_with(b"%PDF-"));

        let (zip_out, _) = archive_engine::run(&[csv_path.clone(), json_out.clone()], "zip", Some(&tmp), None, None).unwrap();
        assert!(zip_out.is_file());
        let (extracted, _) = archive_engine::run(&[zip_out], "extract", Some(&tmp), None, None).unwrap();
        assert!(extracted.is_dir());
        let _ = fs::remove_dir_all(&tmp);
    }
}
