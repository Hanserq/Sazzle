pub mod archive_engine;
pub mod image_engine;
pub mod media_engine;
pub mod office_engine;
pub mod summary_engine;

use crate::models::{BatchResult, ConversionProgressEvent, ConversionRequest};
use crate::modules::find_system_binary;
use crate::settings::downloads_dir;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use tauri::{AppHandle, Emitter};

#[derive(Debug, Clone)]
pub enum ResizeRule {
    Original,
    Scale(f64),
    MaxEdge(u32),
}

#[derive(Debug, Clone)]
pub struct ConversionOptions {
    pub resize: ResizeRule,
    pub quality: u8,
}

impl ConversionOptions {
    pub fn from_ids(resize_id: &str, quality_id: &str, preset: Option<&str>) -> Self {
        let eff_resize = preset.unwrap_or(resize_id);
        let resize = match eff_resize {
            "half" => ResizeRule::Scale(0.5),
            "4k" => ResizeRule::MaxEdge(3840),
            "1080p" => ResizeRule::MaxEdge(1920),
            "720p" => ResizeRule::MaxEdge(1280),
            "800" => ResizeRule::MaxEdge(800),
            _ => ResizeRule::Original,
        };
        let quality = if eff_resize == "compress" {
            65
        } else {
            match quality_id {
                "best" => 95,
                "balanced" => 80,
                "small" => 65,
                _ => 90,
            }
        };
        Self { resize, quality }
    }
}

pub fn unique_file(input: &Path, out_dir: Option<&Path>, suffix: &str, ext: &str) -> PathBuf {
    let dir = out_dir.unwrap_or_else(|| input.parent().unwrap_or_else(|| Path::new(".")));
    let stem = input
        .file_stem()
        .and_then(|s| s.to_str())
        .unwrap_or("output");
    named_file(dir, &format!("{stem} ({suffix})"), ext)
}

pub fn named_file(dir: &Path, base_name: &str, ext: &str) -> PathBuf {
    let clean_ext = ext.trim_start_matches('.');
    let mut candidate = if clean_ext.is_empty() {
        dir.join(base_name)
    } else {
        dir.join(format!("{base_name}.{clean_ext}"))
    };
    let mut idx = 2usize;
    while candidate.exists() {
        candidate = if clean_ext.is_empty() {
            dir.join(format!("{base_name} {idx}"))
        } else {
            dir.join(format!("{base_name} {idx}.{clean_ext}"))
        };
        idx += 1;
    }
    candidate
}

pub fn named_dir(dir: &Path, base_name: &str) -> PathBuf {
    let mut candidate = dir.join(base_name);
    let mut idx = 2usize;
    while candidate.exists() {
        candidate = dir.join(format!("{base_name} {idx}"));
        idx += 1;
    }
    candidate
}

pub fn emit_progress(app: &AppHandle, job_id: &str, done: usize, total: usize, unit: &str, note: Option<&str>) {
    let _ = app.emit(
        "sazzle://progress",
        ConversionProgressEvent {
            job_id: job_id.to_string(),
            done,
            total,
            unit: unit.to_string(),
            note: note.map(String::from),
        },
    );
}

pub async fn run_batch(
    app: AppHandle,
    req: ConversionRequest,
    cancel: Arc<AtomicBool>,
) -> BatchResult {
    let out_dir_buf = if req.to_downloads {
        Some(downloads_dir())
    } else {
        None
    };
    let opts = ConversionOptions::from_ids(&req.resize_id, &req.quality_id, req.preset.as_deref());
    let suffix = match req.preset.as_deref() {
        Some("compress") => "compressed",
        Some(_) => "resized",
        None => "converted",
    };

    tokio::task::spawn_blocking(move || {
        let mut batch = BatchResult::default();
        let inputs: Vec<PathBuf> = req.paths.iter().map(PathBuf::from).collect();
        if inputs.is_empty() || cancel.load(Ordering::Relaxed) {
            return batch;
        }
        let out_dir = out_dir_buf.as_deref();
        let target = req.target.as_str();

        if target == "copy-folder" {
            let parent = out_dir.unwrap_or_else(|| inputs[0].parent().unwrap_or_else(|| Path::new(".")));
            let folder = named_dir(parent, "Sazzle Files");
            if let Err(e) = fs::create_dir_all(&folder) {
                batch.errors.push(e.to_string());
                return batch;
            }
            let total = inputs.len();
            for (i, src) in inputs.iter().enumerate() {
                if cancel.load(Ordering::Relaxed) {
                    break;
                }
                let base = src.file_stem().and_then(|s| s.to_str()).unwrap_or("file");
                let ext = src.extension().and_then(|s| s.to_str()).unwrap_or("");
                let dest = named_file(&folder, base, ext);
                if let Err(e) = fs::copy(src, &dest) {
                    batch.errors.push(format!("{}: {e}", src.display()));
                }
                emit_progress(&app, &req.job_id, i + 1, total, "file", None);
            }
            batch.outputs.push(folder.to_string_lossy().to_string());
            batch.note = Some(format!("Copied {} items", inputs.len()));
            return batch;
        }

        if archive_engine::is_archive_target(target) {
            emit_progress(&app, &req.job_id, 0, 1, "step", Some("Packing archive…"));
            match archive_engine::run(
                &inputs,
                target,
                out_dir,
                req.password.as_deref(),
                find_system_binary(&["7zz", "7z", "7za"]).as_deref(),
            ) {
                Ok((out_path, note)) => {
                    batch.outputs.push(out_path.to_string_lossy().to_string());
                    batch.note = note;
                }
                Err(e) => batch.errors.push(e),
            }
            emit_progress(&app, &req.job_id, 1, 1, "step", None);
            return batch;
        }

        if target == "gif-anim" {
            emit_progress(&app, &req.job_id, 0, 1, "step", Some("Building animated GIF…"));
            match image_engine::make_animated_gif(&inputs, out_dir, &opts) {
                Ok(out_path) => {
                    batch.outputs.push(out_path.to_string_lossy().to_string());
                    batch.note = Some("Animated GIF".to_string());
                }
                Err(e) => batch.errors.push(e),
            }
            emit_progress(&app, &req.job_id, 1, 1, "step", None);
            return batch;
        }

        if target == "pptx" && inputs.len() > 1 && inputs.iter().all(|p| image_engine::is_image_path(p)) {
            emit_progress(&app, &req.job_id, 0, 1, "step", Some("Creating slide deck…"));
            match office_engine::images_to_pptx(&inputs, out_dir) {
                Ok(out_path) => {
                    batch.outputs.push(out_path.to_string_lossy().to_string());
                    batch.note = Some(format!("{} slides", inputs.len()));
                }
                Err(e) => batch.errors.push(e),
            }
            emit_progress(&app, &req.job_id, 1, 1, "step", None);
            return batch;
        }

        let total = inputs.len();
        for (idx, input) in inputs.iter().enumerate() {
            if cancel.load(Ordering::Relaxed) {
                break;
            }
            let before_sz = fs::metadata(input).map(|m| m.len()).unwrap_or(0);
            let res: Result<(PathBuf, Option<String>), String> =
                if matches!(target, "cmp-light" | "cmp-balanced" | "cmp-strong" | "cmp-extreme") {
                    let ext = input.extension().and_then(|s| s.to_str()).unwrap_or("").to_lowercase();
                    if ext == "pdf" {
                        office_engine::compress_pdf(input, target, out_dir)
                    } else if matches!(ext.as_str(), "zip" | "cbz" | "docx" | "xlsx" | "pptx" | "epub" | "odt") {
                        archive_engine::compress_package(input, target, out_dir)
                    } else if media_engine::is_media_path(input) {
                        media_engine::convert(input, target, out_dir, &cancel)
                    } else if image_engine::is_image_path(input) {
                        image_engine::convert(input, target, out_dir, suffix, &opts)
                    } else {
                        Err(format!("Cannot compress {}", input.display()))
                    }
                } else if image_engine::is_image_target(target) && image_engine::is_image_path(input) {
                    image_engine::convert(input, target, out_dir, suffix, &opts)
                } else if media_engine::is_media_target(target)
                    || media_engine::is_media_path(input) && media_engine::is_transcribe_target(target)
                {
                    media_engine::convert(input, target, out_dir, &cancel)
                } else if office_engine::is_office_or_data_target(target) {
                    office_engine::convert(input, target, out_dir, &opts)
                } else if target == "same" && image_engine::is_image_path(input) {
                    let ext = input.extension().and_then(|s| s.to_str()).unwrap_or("png");
                    image_engine::convert(input, ext, out_dir, suffix, &opts)
                } else if target == "same" && media_engine::is_media_path(input) {
                    let ext = input.extension().and_then(|s| s.to_str()).unwrap_or("mp4");
                    media_engine::convert(input, ext, out_dir, &cancel)
                } else {
                    Err(format!("Target \"{target}\" is not supported for {}", input.display()))
                };

            match res {
                Ok((out_path, note)) => {
                    let after_sz = fs::metadata(&out_path).map(|m| m.len()).unwrap_or(0);
                    batch.bytes_before += before_sz;
                    batch.bytes_after += after_sz;
                    if batch.note.is_none() {
                        batch.note = note;
                    }
                    batch.outputs.push(out_path.to_string_lossy().to_string());
                }
                Err(e) => {
                    let name = input.file_name().and_then(|s| s.to_str()).unwrap_or("file");
                    batch.errors.push(format!("{name}: {e}"));
                }
            }
            emit_progress(&app, &req.job_id, idx + 1, total, "file", None);
        }

        batch
    })
    .await
    .unwrap_or_else(|e| {
        let mut b = BatchResult::default();
        b.errors.push(e.to_string());
        b
    })
}
