use crate::models::ModuleStatus;
use crate::settings::{models_dir, tools_dir};
use futures_util::StreamExt;
use sha2::{Digest, Sha256};
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};

struct ModuleSpec {
    id: &'static str,
    name: &'static str,
    subtitle: &'static str,
    estimated_mb: u32,
    exe_names: &'static [&'static str],
    supports_fallback: bool,
    fallback_note: Option<&'static str>,
}

const SPECS: &[ModuleSpec] = &[
    ModuleSpec {
        id: "ffmpeg-media",
        name: "FFmpeg Media Engine",
        subtitle: "WEBM, MKV, AVI, FLV, GIF clip, MP3, OGG, OPUS, WMA, AVIF",
        estimated_mb: 55,
        exe_names: &["ffmpeg"],
        supports_fallback: false,
        fallback_note: None,
    },
    ModuleSpec {
        id: "sevenzip-archive",
        name: "7-Zip (7zz) Archive Engine",
        subtitle: "Solid LZMA2 .7z & AES-256 encrypted .7z archives",
        estimated_mb: 3,
        exe_names: &["7zz", "7z", "7za"],
        supports_fallback: true,
        fallback_note: Some("ZIP / TAR / TAR.GZ work built-in without 7zz"),
    },
    ModuleSpec {
        id: "typst-typesetter",
        name: "Typst Document Typesetter",
        subtitle: "Magazine-grade Word / Markdown / Data -> PDF layout",
        estimated_mb: 16,
        exe_names: &["typst"],
        supports_fallback: true,
        fallback_note: Some("Use Built-in Pure-Rust PDF Renderer"),
    },
    ModuleSpec {
        id: "oxipng-optimizer",
        name: "OxiPNG Lossless Compressor",
        subtitle: "Multi-core lossless PNG size optimizer",
        estimated_mb: 2,
        exe_names: &["oxipng"],
        supports_fallback: true,
        fallback_note: Some("Use Standard PNG Compression (0 MB)"),
    },
    ModuleSpec {
        id: "whisper-transcribe",
        name: "Whisper Speech Models (99 Languages)",
        subtitle: "OpenAI Whisper small (q5_1) + Silero VAD; pairs with whisper-cli",
        estimated_mb: 192,
        exe_names: &["whisper-cli"],
        supports_fallback: false,
        fallback_note: None,
    },
];

fn exe_suffix(name: &str) -> String {
    if cfg!(target_os = "windows") && !name.ends_with(".exe") {
        format!("{name}.exe")
    } else {
        name.to_string()
    }
}

pub fn find_system_binary(names: &[&str]) -> Option<PathBuf> {
    let tools = tools_dir();
    for name in names {
        let candidate = tools.join(exe_suffix(name));
        if candidate.is_file() {
            return Some(candidate);
        }
    }
    if let Ok(path_env) = std::env::var("PATH") {
        for dir in std::env::split_paths(&path_env) {
            for name in names {
                let candidate = dir.join(exe_suffix(name));
                if candidate.is_file() {
                    return Some(candidate);
                }
            }
        }
    }
    if cfg!(target_os = "macos") {
        for dir in ["/opt/homebrew/bin", "/usr/local/bin"] {
            for name in names {
                let candidate = Path::new(dir).join(name);
                if candidate.is_file() {
                    return Some(candidate);
                }
            }
        }
    }
    None
}

fn dir_bytes(path: &Path) -> u64 {
    if path.is_file() {
        return fs::metadata(path).map(|m| m.len()).unwrap_or(0);
    }
    let mut sum = 0;
    if let Ok(entries) = fs::read_dir(path) {
        for e in entries.flatten() {
            sum += dir_bytes(&e.path());
        }
    }
    sum
}

pub fn list_modules() -> Vec<ModuleStatus> {
    let mdir = models_dir();
    SPECS
        .iter()
        .map(|spec| {
            if spec.id == "whisper-transcribe" {
                let model = mdir.join("whisper-small.bin");
                let vad = mdir.join("whisper-vad.bin");
                let cli = find_system_binary(spec.exe_names);
                let installed = model.is_file() && vad.is_file();
                let bytes = dir_bytes(&model) + dir_bytes(&vad);
                return ModuleStatus {
                    id: spec.id.to_string(),
                    name: spec.name.to_string(),
                    subtitle: spec.subtitle.to_string(),
                    estimated_mb: spec.estimated_mb,
                    installed,
                    system_found: cli.is_some(),
                    binary_path: cli.map(|p| p.to_string_lossy().to_string()),
                    bytes_on_disk: bytes,
                    supports_fallback: spec.supports_fallback,
                    fallback_note: spec.fallback_note.map(String::from),
                    platform_supported: !cfg!(all(target_os = "windows", target_arch = "x86")),
                };
            }
            let found = find_system_binary(spec.exe_names);
            let local_file = tools_dir().join(exe_suffix(spec.exe_names[0]));
            let bytes = if local_file.is_file() {
                dir_bytes(&local_file)
            } else {
                0
            };
            ModuleStatus {
                id: spec.id.to_string(),
                name: spec.name.to_string(),
                subtitle: spec.subtitle.to_string(),
                estimated_mb: spec.estimated_mb,
                installed: found.is_some(),
                system_found: found.is_some() && !local_file.is_file(),
                binary_path: found.map(|p| p.to_string_lossy().to_string()),
                bytes_on_disk: bytes,
                supports_fallback: spec.supports_fallback,
                fallback_note: spec.fallback_note.map(String::from),
                platform_supported: true,
            }
        })
        .collect()
}

pub async fn install_module(id: &str) -> Result<ModuleStatus, String> {
    match id {
        "whisper-transcribe" => {
            let mdir = models_dir();
            download_verified(
                "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin",
                &mdir.join("whisper-small.bin"),
                Some("ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb"),
            )
            .await?;
            download_verified(
                "https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v6.2.0.bin",
                &mdir.join("whisper-vad.bin"),
                Some("2aa269b785eeb53a82983a20501ddf7c1d9c48e33ab63a41391ac6c9f7fb6987"),
            )
            .await?;
        }
        "oxipng-optimizer" => {
            let (url, exe_member) = oxipng_artifact()?;
            install_archive_binary(url, exe_member, "oxipng").await?;
        }
        "typst-typesetter" => {
            let (url, exe_member) = typst_artifact()?;
            install_archive_binary(url, exe_member, "typst").await?;
        }
        "sevenzip-archive" => {
            let (url, exe_member) = sevenzip_artifact()?;
            install_archive_binary(url, exe_member, "7zz").await?;
        }
        "ffmpeg-media" => {
            let (url, exe_member) = ffmpeg_artifact()?;
            install_archive_binary(url, exe_member, "ffmpeg").await?;
        }
        _ => return Err(format!("Unknown module: {id}")),
    }
    list_modules()
        .into_iter()
        .find(|m| m.id == id)
        .ok_or_else(|| "Module status lookup failed".to_string())
}

pub fn remove_module(id: &str) -> Result<(), String> {
    if id == "whisper-transcribe" {
        let _ = fs::remove_file(models_dir().join("whisper-small.bin"));
        let _ = fs::remove_file(models_dir().join("whisper-vad.bin"));
        return Ok(());
    }
    if let Some(spec) = SPECS.iter().find(|s| s.id == id) {
        for name in spec.exe_names {
            let p = tools_dir().join(exe_suffix(name));
            if p.is_file() {
                fs::remove_file(p).map_err(|e| e.to_string())?;
            }
        }
    }
    Ok(())
}

fn oxipng_artifact() -> Result<(&'static str, &'static str), String> {
    match (std::env::consts::OS, std::env::consts::ARCH) {
        ("windows", "x86_64") => Ok(("https://github.com/shssoichiro/oxipng/releases/latest/download/oxipng-10.2.1-x86_64-pc-windows-msvc.zip", "oxipng.exe")),
        ("windows", "aarch64") => Ok(("https://github.com/shssoichiro/oxipng/releases/latest/download/oxipng-10.2.1-aarch64-pc-windows-msvc.zip", "oxipng.exe")),
        ("windows", "x86") => Ok(("https://github.com/shssoichiro/oxipng/releases/latest/download/oxipng-10.2.1-i686-pc-windows-msvc.zip", "oxipng.exe")),
        ("linux", "x86_64") => Ok(("https://github.com/shssoichiro/oxipng/releases/latest/download/oxipng-10.2.1-x86_64-unknown-linux-musl.tar.gz", "oxipng")),
        ("linux", "aarch64") => Ok(("https://github.com/shssoichiro/oxipng/releases/latest/download/oxipng-10.2.1-aarch64-unknown-linux-musl.tar.gz", "oxipng")),
        ("macos", "aarch64") => Ok(("https://github.com/shssoichiro/oxipng/releases/latest/download/oxipng-10.2.1-aarch64-apple-darwin.tar.gz", "oxipng")),
        ("macos", "x86_64") => Ok(("https://github.com/shssoichiro/oxipng/releases/latest/download/oxipng-10.2.1-x86_64-apple-darwin.tar.gz", "oxipng")),
        (os, arch) => Err(format!("Install oxipng via package manager on {os}/{arch}")),
    }
}

fn typst_artifact() -> Result<(&'static str, &'static str), String> {
    match (std::env::consts::OS, std::env::consts::ARCH) {
        ("windows", "x86_64") => Ok(("https://github.com/typst/typst/releases/latest/download/typst-x86_64-pc-windows-msvc.zip", "typst.exe")),
        ("windows", "aarch64") => Ok(("https://github.com/typst/typst/releases/latest/download/typst-aarch64-pc-windows-msvc.zip", "typst.exe")),
        ("linux", "x86_64") => Ok(("https://github.com/typst/typst/releases/latest/download/typst-x86_64-unknown-linux-musl.tar.xz", "typst")),
        ("linux", "aarch64") => Ok(("https://github.com/typst/typst/releases/latest/download/typst-aarch64-unknown-linux-musl.tar.xz", "typst")),
        ("macos", "aarch64") => Ok(("https://github.com/typst/typst/releases/latest/download/typst-aarch64-apple-darwin.tar.xz", "typst")),
        ("macos", "x86_64") => Ok(("https://github.com/typst/typst/releases/latest/download/typst-x86_64-apple-darwin.tar.xz", "typst")),
        (os, arch) => Err(format!("Install typst via package manager on {os}/{arch}")),
    }
}

fn sevenzip_artifact() -> Result<(&'static str, &'static str), String> {
    match (std::env::consts::OS, std::env::consts::ARCH) {
        ("windows", _) => Ok(("https://www.7-zip.org/a/7zr.exe", "7zr.exe")),
        ("linux", "x86_64") => Ok(("https://github.com/ip7z/7zip/releases/download/24.09/7z2409-linux-x64.tar.xz", "7zz")),
        ("linux", "aarch64") => Ok(("https://github.com/ip7z/7zip/releases/download/24.09/7z2409-linux-arm64.tar.xz", "7zz")),
        ("linux", "arm") => Ok(("https://github.com/ip7z/7zip/releases/download/24.09/7z2409-linux-arm.tar.xz", "7zz")),
        ("macos", _) => Ok(("https://github.com/ip7z/7zip/releases/download/24.09/7z2409-mac.tar.xz", "7zz")),
        (os, arch) => Err(format!("Install 7zz via package manager on {os}/{arch}")),
    }
}

fn ffmpeg_artifact() -> Result<(&'static str, &'static str), String> {
    match (std::env::consts::OS, std::env::consts::ARCH) {
        ("windows", "x86_64") => Ok(("https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-essentials.zip", "ffmpeg.exe")),
        ("linux", "x86_64") => Ok(("https://johnvansickle.com/ffmpeg/releases/ffmpeg-release-amd64-static.tar.xz", "ffmpeg")),
        ("linux", "aarch64") => Ok(("https://johnvansickle.com/ffmpeg/releases/ffmpeg-release-arm64-static.tar.xz", "ffmpeg")),
        ("macos", _) => Ok(("https://evermeet.cx/ffmpeg/getrelease/zip", "ffmpeg")),
        (os, arch) => Err(format!("Install ffmpeg via your system package manager on {os}/{arch}")),
    }
}

async fn download_verified(url: &str, dest: &Path, expected_sha256: Option<&str>) -> Result<(), String> {
    let client = reqwest::Client::builder()
        .user_agent("Sazzle-Desktop/1.0")
        .build()
        .map_err(|e| e.to_string())?;
    let resp = client.get(url).send().await.map_err(|e| e.to_string())?;
    if !resp.status().is_success() {
        return Err(format!("Download failed: HTTP {}", resp.status()));
    }
    let tmp = dest.with_extension("part");
    let mut file = fs::File::create(&tmp).map_err(|e| e.to_string())?;
    let mut hasher = Sha256::new();
    let mut stream = resp.bytes_stream();
    while let Some(chunk) = stream.next().await {
        let bytes = chunk.map_err(|e| e.to_string())?;
        hasher.update(&bytes);
        file.write_all(&bytes).map_err(|e| e.to_string())?;
    }
    drop(file);
    let actual = hex::encode(hasher.finalize());
    if let Some(expected) = expected_sha256 {
        if !actual.eq_ignore_ascii_case(expected) {
            let _ = fs::remove_file(&tmp);
            return Err(format!("SHA-256 mismatch for {}", dest.display()));
        }
    }
    fs::rename(&tmp, dest).map_err(|e| e.to_string())?;
    Ok(())
}

async fn install_archive_binary(url: &str, member_name: &str, target_name: &str) -> Result<(), String> {
    let tmp_dir = std::env::temp_dir().join(format!("sazzle-dl-{}", uuid::Uuid::new_v4()));
    fs::create_dir_all(&tmp_dir).map_err(|e| e.to_string())?;
    let file_name = url.split('/').last().unwrap_or("module.bin");
    let archive_path = tmp_dir.join(file_name);
    download_verified(url, &archive_path, None).await?;

    let dest = tools_dir().join(exe_suffix(target_name));
    if url.ends_with(".exe") {
        fs::copy(&archive_path, &dest).map_err(|e| e.to_string())?;
    } else if url.ends_with(".zip") {
        let f = fs::File::open(&archive_path).map_err(|e| e.to_string())?;
        let mut zip = zip::ZipArchive::new(f).map_err(|e| e.to_string())?;
        let mut found = false;
        for i in 0..zip.len() {
            let mut entry = zip.by_index(i).map_err(|e| e.to_string())?;
            let entry_name = entry.name().rsplit('/').next().unwrap_or("");
            if entry_name == member_name {
                let mut out = fs::File::create(&dest).map_err(|e| e.to_string())?;
                std::io::copy(&mut entry, &mut out).map_err(|e| e.to_string())?;
                found = true;
                break;
            }
        }
        if !found {
            let _ = fs::remove_dir_all(&tmp_dir);
            return Err(format!("Binary {member_name} not found in archive"));
        }
    } else if url.ends_with(".tar.gz") {
        let f = fs::File::open(&archive_path).map_err(|e| e.to_string())?;
        let gz = flate2::read::GzDecoder::new(f);
        let mut tar = tar::Archive::new(gz);
        let mut found = false;
        for entry in tar.entries().map_err(|e| e.to_string())? {
            let mut e = entry.map_err(|e| e.to_string())?;
            let p = e.path().map_err(|e| e.to_string())?;
            if p.file_name().and_then(|n| n.to_str()) == Some(member_name) {
                let mut out = fs::File::create(&dest).map_err(|e| e.to_string())?;
                std::io::copy(&mut e, &mut out).map_err(|e| e.to_string())?;
                found = true;
                break;
            }
        }
        if !found {
            let _ = fs::remove_dir_all(&tmp_dir);
            return Err(format!("Binary {member_name} not found in tar.gz"));
        }
    } else {
        // .tar.xz via system tar (present on macOS, Linux, Windows 10+)
        let status = std::process::Command::new("tar")
            .arg("-xf")
            .arg(&archive_path)
            .arg("-C")
            .arg(&tmp_dir)
            .status()
            .map_err(|e| format!("tar extraction failed: {e}"))?;
        if !status.success() {
            let _ = fs::remove_dir_all(&tmp_dir);
            return Err("tar extraction failed".to_string());
        }
        let mut found = None;
        for entry in walkdir::WalkDir::new(&tmp_dir).into_iter().flatten() {
            if entry.file_type().is_file()
                && entry.file_name().to_str() == Some(member_name)
            {
                found = Some(entry.path().to_path_buf());
                break;
            }
        }
        let Some(src) = found else {
            let _ = fs::remove_dir_all(&tmp_dir);
            return Err(format!("Binary {member_name} not found in tar.xz"));
        };
        fs::copy(src, &dest).map_err(|e| e.to_string())?;
    }

    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        if let Ok(meta) = fs::metadata(&dest) {
            let mut perms = meta.permissions();
            perms.set_mode(0o755);
            let _ = fs::set_permissions(&dest, perms);
        }
    }
    let _ = fs::remove_dir_all(&tmp_dir);
    Ok(())
}
