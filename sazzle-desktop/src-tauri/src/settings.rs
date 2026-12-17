use crate::models::{HistoryEntry, StoredSettings, WorkspaceConfig, WorkspaceMode, WorkspacesState};
use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;

pub fn app_support_dir() -> PathBuf {
    let base = dirs::data_local_dir()
        .or_else(dirs::config_dir)
        .unwrap_or_else(std::env::temp_dir);
    let dir = base.join("Sazzle");
    let _ = fs::create_dir_all(&dir);
    dir
}

pub fn models_dir() -> PathBuf {
    let dir = app_support_dir().join("models");
    let _ = fs::create_dir_all(&dir);
    dir
}

pub fn tools_dir() -> PathBuf {
    let dir = app_support_dir().join("tools");
    let _ = fs::create_dir_all(&dir);
    dir
}

pub fn downloads_dir() -> PathBuf {
    dirs::download_dir().unwrap_or_else(|| {
        dirs::home_dir()
            .unwrap_or_else(std::env::temp_dir)
            .join("Downloads")
    })
}

pub fn default_workspaces() -> Vec<WorkspaceConfig> {
    vec![
        WorkspaceConfig {
            id: "all-rooms".to_string(),
            name: "All Rooms (Default)".to_string(),
            mode: WorkspaceMode::Rooms,
            custom_slots: vec![
                "png", "jpg", "webp", "nobg", "pdf", "docx", "xlsx", "mp4",
            ]
            .into_iter()
            .map(String::from)
            .collect(),
            room_slots: HashMap::new(),
            builtin: true,
        },
        WorkspaceConfig {
            id: "quick-custom".to_string(),
            name: "My Custom Ring".to_string(),
            mode: WorkspaceMode::Direct,
            custom_slots: vec![
                "png", "jpg", "webp", "nobg", "pdf", "docx", "xlsx", "mp4",
            ]
            .into_iter()
            .map(String::from)
            .collect(),
            room_slots: HashMap::new(),
            builtin: true,
        },
        WorkspaceConfig {
            id: "web-designer".to_string(),
            name: "Designer & Web".to_string(),
            mode: WorkspaceMode::Direct,
            custom_slots: vec![
                "webp", "png", "avif", "svg", "ico", "nobg", "cmp-100k", "square",
            ]
            .into_iter()
            .map(String::from)
            .collect(),
            room_slots: HashMap::new(),
            builtin: true,
        },
        WorkspaceConfig {
            id: "dev-data".to_string(),
            name: "Developer & Data".to_string(),
            mode: WorkspaceMode::Direct,
            custom_slots: vec![
                "json", "csv", "xlsx", "sql", "yaml", "md", "webp", "ico",
            ]
            .into_iter()
            .map(String::from)
            .collect(),
            room_slots: HashMap::new(),
            builtin: true,
        },
        WorkspaceConfig {
            id: "office-admin".to_string(),
            name: "Office & Docs".to_string(),
            mode: WorkspaceMode::Direct,
            custom_slots: vec![
                "pdf", "docx", "docx-ocr", "xlsx", "csv", "epub", "jpg", "cmp-1m",
            ]
            .into_iter()
            .map(String::from)
            .collect(),
            room_slots: HashMap::new(),
            builtin: true,
        },
        WorkspaceConfig {
            id: "creator-media".to_string(),
            name: "Creator & Media".to_string(),
            mode: WorkspaceMode::Direct,
            custom_slots: vec![
                "mp4", "vid-gif", "vid-compress", "vid-1080p", "tr-srt", "mp3", "webp", "nobg",
            ]
            .into_iter()
            .map(String::from)
            .collect(),
            room_slots: HashMap::new(),
            builtin: true,
        },
    ]
}

pub fn load_settings() -> StoredSettings {
    let path = app_support_dir().join("settings.json");
    fs::read_to_string(path)
        .ok()
        .and_then(|s| serde_json::from_str::<StoredSettings>(&s).ok())
        .unwrap_or_default()
}

pub fn save_settings(settings: &StoredSettings) -> Result<(), String> {
    let path = app_support_dir().join("settings.json");
    let json = serde_json::to_string_pretty(settings).map_err(|e| e.to_string())?;
    fs::write(path, json).map_err(|e| e.to_string())
}

pub fn load_workspaces() -> WorkspacesState {
    let path = app_support_dir().join("workspaces.json");
    if let Ok(raw) = fs::read_to_string(path) {
        if let Ok(mut parsed) = serde_json::from_str::<WorkspacesState>(&raw) {
            if !parsed.workspaces.is_empty() {
                if !parsed
                    .workspaces
                    .iter()
                    .any(|w| w.id == parsed.active_id)
                {
                    parsed.active_id = parsed.workspaces[0].id.clone();
                }
                return parsed;
            }
        }
    }
    WorkspacesState {
        active_id: "all-rooms".to_string(),
        workspaces: default_workspaces(),
    }
}

pub fn save_workspaces(state: &WorkspacesState) -> Result<(), String> {
    let path = app_support_dir().join("workspaces.json");
    let json = serde_json::to_string_pretty(state).map_err(|e| e.to_string())?;
    fs::write(path, json).map_err(|e| e.to_string())
}

pub fn load_history() -> Vec<HistoryEntry> {
    let path = app_support_dir().join("history.json");
    fs::read_to_string(path)
        .ok()
        .and_then(|s| serde_json::from_str::<Vec<HistoryEntry>>(&s).ok())
        .unwrap_or_default()
}

pub fn record_history(outputs: &[String], target: &str) -> Vec<HistoryEntry> {
    if outputs.is_empty() {
        return load_history();
    }
    let mut list = load_history();
    let ts = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    list.insert(
        0,
        HistoryEntry {
            id: uuid::Uuid::new_v4().to_string(),
            paths: outputs.to_vec(),
            target: target.to_string(),
            timestamp: ts,
        },
    );
    list.truncate(40);
    let path = app_support_dir().join("history.json");
    if let Ok(json) = serde_json::to_string_pretty(&list) {
        let _ = fs::write(path, json);
    }
    list
}
