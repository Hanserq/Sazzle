use super::unique_file;
use crate::modules::find_system_binary;
use crate::settings::models_dir;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicBool, Ordering};

const MEDIA_EXTS: &[&str] = &[
    "mp4", "mov", "webm", "mkv", "avi", "flv", "m4v", "ts", "mts", "mp3", "wav", "m4a", "flac",
    "ogg", "aiff", "opus", "aac", "caf", "alac", "wma",
];

const MEDIA_TARGETS: &[&str] = &[
    "mp4", "mov", "webm", "mkv", "avi", "flv", "vid-gif", "vid-compress", "vid-mute", "vid-mp3",
    "vid-1080p", "vid-720p", "vup-turbo-1080p", "vup-turbo-4k", "vup-clean", "vup-clean-1080p",
    "vup-1080p", "vup-2k", "vup-4k", "vup-fast", "mp3", "wav", "m4a", "flac", "ogg", "aiff",
    "opus", "aac", "caf", "alac", "wma",
    "cmp-light", "cmp-balanced", "cmp-strong", "cmp-extreme",
];

const TRANSCRIBE_TARGETS: &[&str] = &[
    "tr-srt", "tr-vtt", "tr-lrc", "tr-ass", "tr-sbv", "tr-ttml", "tr-txt", "tr-docx", "tr-md",
];

pub fn is_media_path(path: &Path) -> bool {
    path.extension()
        .and_then(|s| s.to_str())
        .map(|e| MEDIA_EXTS.contains(&e.to_lowercase().as_str()))
        .unwrap_or(false)
}

pub fn is_media_target(target: &str) -> bool {
    MEDIA_TARGETS.contains(&target)
}

pub fn is_transcribe_target(target: &str) -> bool {
    TRANSCRIBE_TARGETS.contains(&target)
}

pub fn convert(
    input: &Path,
    target: &str,
    out_dir: Option<&Path>,
    cancel: &AtomicBool,
) -> Result<(PathBuf, Option<String>), String> {
    if cancel.load(Ordering::Relaxed) {
        return Err("Cancelled".to_string());
    }
    if is_transcribe_target(target) {
        return run_transcribe(input, target, out_dir);
    }
    let ffmpeg = find_system_binary(&["ffmpeg"]).ok_or_else(|| {
        "FFmpeg module is required for video/audio conversion. Install it from Settings -> Modules."
            .to_string()
    })?;

    let is_audio_only = input
        .extension()
        .and_then(|s| s.to_str())
        .map(|e| ["mp3", "wav", "m4a", "flac", "ogg", "aiff", "opus", "aac", "caf", "alac", "wma"].contains(&e.to_lowercase().as_str()))
        .unwrap_or(false);

    let (ext, args): (&str, Vec<&str>) = match target {
        "cmp-light" if is_audio_only => ("m4a", vec!["-vn", "-c:a", "aac", "-b:a", "160k"]),
        "cmp-balanced" if is_audio_only => ("m4a", vec!["-vn", "-c:a", "aac", "-b:a", "128k"]),
        "cmp-strong" if is_audio_only => ("m4a", vec!["-vn", "-c:a", "aac", "-b:a", "96k"]),
        "cmp-extreme" if is_audio_only => ("m4a", vec!["-vn", "-ac", "1", "-c:a", "aac", "-b:a", "48k"]),
        "cmp-light" => ("mp4", vec!["-vf", "scale=-2:'min(1080,ih)'", "-c:v", "libx264", "-preset", "medium", "-crf", "22", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "160k", "-movflags", "+faststart"]),
        "cmp-balanced" => ("mp4", vec!["-vf", "scale=-2:'min(1080,ih)'", "-c:v", "libx264", "-preset", "medium", "-crf", "25", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "128k", "-movflags", "+faststart"]),
        "cmp-strong" => ("mp4", vec!["-vf", "scale=-2:'min(720,ih)'", "-c:v", "libx264", "-preset", "medium", "-crf", "28", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "96k", "-movflags", "+faststart"]),
        "cmp-extreme" => ("mp4", vec!["-vf", "scale=-2:'min(480,ih)'", "-c:v", "libx264", "-preset", "medium", "-crf", "32", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "64k", "-movflags", "+faststart"]),
        "mp4" => ("mp4", vec!["-c:v", "libx264", "-preset", "medium", "-crf", "20", "-c:a", "aac", "-movflags", "+faststart"]),
        "mov" => ("mov", vec!["-c:v", "libx264", "-c:a", "aac"]),
        "webm" => ("webm", vec!["-c:v", "libvpx-vp9", "-crf", "30", "-b:v", "0", "-c:a", "libopus"]),
        "mkv" => ("mkv", vec!["-c", "copy"]),
        "avi" => ("avi", vec!["-c:v", "mpeg4", "-q:v", "4", "-c:a", "libmp3lame"]),
        "flv" => ("flv", vec!["-c:v", "flv", "-c:a", "mp3"]),
        "vid-gif" => ("gif", vec!["-vf", "fps=15,scale=640:-1:flags=lanczos", "-loop", "0"]),
        "vid-compress" => ("mp4", vec!["-c:v", "libx264", "-crf", "28", "-preset", "medium", "-c:a", "aac", "-b:a", "128k"]),
        "vid-mute" => ("mp4", vec!["-c:v", "copy", "-an"]),
        "vid-mp3" => ("mp3", vec!["-vn", "-c:a", "libmp3lame", "-q:a", "2"]),
        "vid-1080p" | "vup-1080p" | "vup-turbo-1080p" | "vup-clean-1080p" => ("mp4", vec!["-vf", "scale=-2:1080:flags=lanczos", "-c:v", "libx264", "-crf", "18", "-c:a", "copy"]),
        "vid-720p" => ("mp4", vec!["-vf", "scale=-2:720:flags=lanczos", "-c:v", "libx264", "-crf", "20", "-c:a", "copy"]),
        "vup-2k" => ("mp4", vec!["-vf", "scale=-2:1440:flags=lanczos", "-c:v", "libx264", "-crf", "18", "-c:a", "copy"]),
        "vup-4k" | "vup-turbo-4k" => ("mp4", vec!["-vf", "scale=-2:2160:flags=lanczos", "-c:v", "libx264", "-crf", "18", "-c:a", "copy"]),
        "vup-clean" => ("mp4", vec!["-vf", "hqdn3d=2:1.5:3:2.5", "-c:v", "libx264", "-crf", "18", "-c:a", "copy"]),
        "vup-fast" => ("mp4", vec!["-vf", "scale=iw*2:ih*2:flags=lanczos", "-c:v", "libx264", "-crf", "19", "-c:a", "copy"]),
        "mp3" => ("mp3", vec!["-vn", "-c:a", "libmp3lame", "-b:a", "192k"]),
        "wav" => ("wav", vec!["-vn", "-c:a", "pcm_s16le"]),
        "m4a" | "aac" => (if target == "aac" { "aac" } else { "m4a" }, vec!["-vn", "-c:a", "aac", "-b:a", "192k"]),
        "flac" => ("flac", vec!["-vn", "-c:a", "flac"]),
        "ogg" => ("ogg", vec!["-vn", "-c:a", "libvorbis", "-q:a", "5"]),
        "opus" => ("opus", vec!["-vn", "-c:a", "libopus", "-b:a", "128k"]),
        "aiff" => ("aiff", vec!["-vn", "-c:a", "pcm_s16be"]),
        "caf" => ("caf", vec!["-vn", "-c:a", "pcm_s16be"]),
        "alac" => ("m4a", vec!["-vn", "-c:a", "alac"]),
        "wma" => ("wma", vec!["-vn", "-c:a", "wmav2"]),
        _ => return Err(format!("Unsupported media target: {target}")),
    };

    let out_url = unique_file(input, out_dir, "converted", ext);
    let status = Command::new(ffmpeg)
        .args(["-y", "-i"])
        .arg(input)
        .args(args)
        .arg(&out_url)
        .status()
        .map_err(|e| e.to_string())?;
    if !status.success() {
        let _ = fs::remove_file(&out_url);
        return Err(format!("FFmpeg conversion failed for .{ext}"));
    }
    Ok((out_url, None))
}

fn run_transcribe(input: &Path, target: &str, out_dir: Option<&Path>) -> Result<(PathBuf, Option<String>), String> {
    let whisper = find_system_binary(&["whisper-cli"]).ok_or_else(|| {
        "Install Whisper models + whisper-cli in Modules for offline audio/video transcription"
            .to_string()
    })?;
    let model = models_dir().join("whisper-small.bin");
    if !model.is_file() {
        return Err("Whisper model missing; download it from Settings -> Modules".to_string());
    }
    let ext = target.trim_start_matches("tr-");
    let out_url = unique_file(input, out_dir, "transcript", ext);
    let tmp_wav = std::env::temp_dir().join(format!("sazzle-tr-{}.wav", uuid::Uuid::new_v4()));
    if let Some(ffmpeg) = find_system_binary(&["ffmpeg"]) {
        let _ = Command::new(ffmpeg)
            .args(["-y", "-i"])
            .arg(input)
            .args(["-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le"])
            .arg(&tmp_wav)
            .status();
    }
    let audio_in = if tmp_wav.is_file() { &tmp_wav } else { input };
    let flag = match ext {
        "srt" => "-osrt",
        "vtt" => "-ovtt",
        "lrc" => "-olrc",
        _ => "-otxt",
    };
    let out_prefix = out_url.with_extension("");
    let status = Command::new(whisper)
        .arg("-m")
        .arg(&model)
        .arg("-f")
        .arg(audio_in)
        .arg(flag)
        .arg("-of")
        .arg(&out_prefix)
        .status()
        .map_err(|e| e.to_string())?;
    let _ = fs::remove_file(&tmp_wav);
    if !status.success() {
        return Err("whisper-cli transcription failed".to_string());
    }
    Ok((out_url, Some("Transcribed with Whisper".to_string())))
}
