use serde::{Deserialize, Serialize};
use std::collections::HashMap;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct ThemeHues {
    pub tint: Option<f64>,
    pub accent: Option<f64>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct LookSettings {
    pub theme_id: String,
    pub custom: ThemeHues,
    pub frost: f64,
    pub darkness: f64,
}

impl Default for LookSettings {
    fn default() -> Self {
        Self {
            theme_id: "rose-gold".to_string(),
            custom: ThemeHues {
                tint: Some(342.0),
                accent: Some(346.0),
            },
            frost: 0.25,
            darkness: 0.38,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct DragShortcut {
    pub modifiers: Vec<String>,
    pub key: Option<String>,
}

impl Default for DragShortcut {
    fn default() -> Self {
        Self {
            modifiers: vec!["ctrl".to_string()],
            key: None,
        }
    }
}

fn default_true() -> bool {
    true
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct StoredSettings {
    pub resize_id: String,
    pub quality_id: String,
    pub keep_on_top: bool,
    pub show_in_dock: bool,
    pub keep_orb_visible: bool,
    pub summon_on_drag: bool,
    pub drag_shortcut: DragShortcut,
    pub require_control_drag: bool,
    pub hover_haptics: bool,
    pub conversion_sounds: bool,
    #[serde(default = "default_true")]
    pub auto_check_updates: bool,
    #[serde(default)]
    pub auto_install_updates: bool,
    pub global_hotkey: String,
    pub ai_endpoint: String,
    pub ai_model: String,
    pub look: LookSettings,
}

impl Default for StoredSettings {
    fn default() -> Self {
        Self {
            resize_id: "original".to_string(),
            quality_id: "high".to_string(),
            keep_on_top: true,
            show_in_dock: true,
            keep_orb_visible: false,
            summon_on_drag: true,
            drag_shortcut: DragShortcut::default(),
            require_control_drag: false,
            hover_haptics: false,
            conversion_sounds: false,
            auto_check_updates: true,
            auto_install_updates: false,
            global_hotkey: if cfg!(target_os = "macos") {
                "CommandOrControl+Shift+K".to_string()
            } else {
                "Ctrl+Shift+K".to_string()
            },
            ai_endpoint: "http://localhost:11434".to_string(),
            ai_model: "llama3.2".to_string(),
            look: LookSettings::default(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum WorkspaceMode {
    Rooms,
    Direct,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct WorkspaceConfig {
    pub id: String,
    pub name: String,
    pub mode: WorkspaceMode,
    pub custom_slots: Vec<String>,
    pub room_slots: HashMap<String, Vec<String>>,
    pub builtin: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct WorkspacesState {
    pub active_id: String,
    pub workspaces: Vec<WorkspaceConfig>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HistoryEntry {
    pub id: String,
    pub paths: Vec<String>,
    pub target: String,
    pub timestamp: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ConversionRequest {
    pub job_id: String,
    pub paths: Vec<String>,
    pub target: String,
    pub to_downloads: bool,
    pub preset: Option<String>,
    pub password: Option<String>,
    pub watermark: Option<String>,
    pub resize_id: String,
    pub quality_id: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ConversionProgressEvent {
    pub job_id: String,
    pub done: usize,
    pub total: usize,
    pub unit: String,
    pub note: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct BatchResult {
    pub outputs: Vec<String>,
    pub errors: Vec<String>,
    pub pages: usize,
    pub bytes_before: u64,
    pub bytes_after: u64,
    pub note: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CompressEstimate {
    pub id: String,
    pub before: u64,
    pub after: Option<u64>,
    pub note: String,
    pub approximate: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PhotoCrop {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct ToneCurvePayload {
    pub blacks: f64,
    pub shadows: f64,
    pub midtones: f64,
    pub highlights: f64,
    pub whites: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct HslAdjustmentPayload {
    pub hue: Vec<f64>,
    pub saturation: Vec<f64>,
    pub luminance: Vec<f64>,
}

impl Default for HslAdjustmentPayload {
    fn default() -> Self {
        Self {
            hue: vec![0.0; 8],
            saturation: vec![0.0; 8],
            luminance: vec![0.0; 8],
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct SelectivePointPayload {
    pub x: f64,
    pub y: f64,
    pub radius: f64,
    pub brightness: f64,
    pub contrast: f64,
    pub saturation: f64,
    pub structure: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct HealSpotPayload {
    pub x: f64,
    pub y: f64,
    pub source_x: f64,
    pub source_y: f64,
    pub radius: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct PhotoAdjust {
    pub brightness: f64,
    pub contrast: f64,
    pub saturation: f64,
    pub warmth: f64,
    pub exposure: f64,
    pub highlights: f64,
    pub shadows: f64,
    pub whites: f64,
    pub blacks: f64,
    pub vibrance: f64,
    pub tint: f64,
    pub texture: f64,
    pub clarity: f64,
    pub ambiance: f64,
    pub dehaze: f64,
    pub fade: f64,
    pub sharpness: f64,
    pub noise_reduction: f64,
    pub vignette: f64,
    pub vignette_midpoint: f64,
    pub grain: f64,
    pub shadow_hue: f64,
    pub shadow_sat: f64,
    pub highlight_hue: f64,
    pub highlight_sat: f64,
    pub color_balance: f64,
    pub curve: ToneCurvePayload,
    pub hsl: HslAdjustmentPayload,
}

impl Default for PhotoAdjust {
    fn default() -> Self {
        Self {
            brightness: 0.0,
            contrast: 0.0,
            saturation: 0.0,
            warmth: 0.0,
            exposure: 0.0,
            highlights: 0.0,
            shadows: 0.0,
            whites: 0.0,
            blacks: 0.0,
            vibrance: 0.0,
            tint: 0.0,
            texture: 0.0,
            clarity: 0.0,
            ambiance: 0.0,
            dehaze: 0.0,
            fade: 0.0,
            sharpness: 0.0,
            noise_reduction: 0.0,
            vignette: 0.0,
            vignette_midpoint: 50.0,
            grain: 0.0,
            shadow_hue: 0.0,
            shadow_sat: 0.0,
            highlight_hue: 0.0,
            highlight_sat: 0.0,
            color_balance: 0.0,
            curve: ToneCurvePayload::default(),
            hsl: HslAdjustmentPayload::default(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct PhotoEditsPayload {
    pub path: String,
    pub to_downloads: bool,
    pub rotation: i32,
    pub flip_h: bool,
    pub flip_v: bool,
    pub crop: Option<PhotoCrop>,
    pub straighten: f64,
    pub perspective_v: f64,
    pub perspective_h: f64,
    pub scale: f64,
    pub quality: u8,
    pub cutout: bool,
    pub format: Option<String>,
    pub adjust: PhotoAdjust,
    pub selective_points: Vec<SelectivePointPayload>,
    pub heal_spots: Vec<HealSpotPayload>,
}

impl Default for PhotoEditsPayload {
    fn default() -> Self {
        Self {
            path: String::new(),
            to_downloads: false,
            rotation: 0,
            flip_h: false,
            flip_v: false,
            crop: None,
            straighten: 0.0,
            perspective_v: 0.0,
            perspective_h: 0.0,
            scale: 1.0,
            quality: 92,
            cutout: false,
            format: None,
            adjust: PhotoAdjust::default(),
            selective_points: Vec::new(),
            heal_spots: Vec::new(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ModuleStatus {
    pub id: String,
    pub name: String,
    pub subtitle: String,
    pub estimated_mb: u32,
    pub installed: bool,
    pub system_found: bool,
    pub binary_path: Option<String>,
    pub bytes_on_disk: u64,
    pub supports_fallback: bool,
    pub fallback_note: Option<String>,
    pub platform_supported: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SummaryFact {
    pub label: String,
    pub value: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SummaryContent {
    pub doc_type: String,
    pub title: String,
    pub tldr: String,
    pub points: Vec<String>,
    pub facts: Vec<SummaryFact>,
    pub actions: Vec<String>,
    pub keywords: Vec<String>,
    pub questions: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SummaryResponse {
    pub name: String,
    pub kind: String,
    pub pages: Option<usize>,
    pub raw_text: String,
    pub peek_sentences: Vec<String>,
    pub engine_used: String,
    pub summary: SummaryContent,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BootstrapPayload {
    pub version: String,
    pub os: String,
    pub arch: String,
    pub settings: StoredSettings,
    pub workspaces: WorkspacesState,
    pub history: Vec<HistoryEntry>,
    pub modules: Vec<ModuleStatus>,
    pub downloads_dir: String,
}
