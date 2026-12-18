use super::{named_dir, named_file};
use flate2::read::GzDecoder;
use flate2::write::GzEncoder;
use flate2::Compression;
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::Command;
use walkdir::WalkDir;
use zip::write::SimpleFileOptions;
use zip::{AesMode, CompressionMethod, ZipArchive, ZipWriter};

const ARCHIVE_TARGETS: &[&str] = &[
    "zip", "7z", "tar-gz", "tar", "tar-xz", "tar-zst", "tar-bz2", "zip-lock", "7z-lock", "cbz",
    "extract",
];

pub fn is_archive_target(target: &str) -> bool {
    ARCHIVE_TARGETS.contains(&target)
}

pub fn run(
    inputs: &[PathBuf],
    target: &str,
    out_dir: Option<&Path>,
    password: Option<&str>,
    seven_zip: Option<&Path>,
) -> Result<(PathBuf, Option<String>), String> {
    if inputs.is_empty() {
        return Err("No files dropped".to_string());
    }
    let first = &inputs[0];
    if target == "extract" {
        return extract(first, out_dir, password, seven_zip);
    }

    let clean_pw = password.filter(|p| !p.is_empty());
    if matches!(target, "zip-lock" | "7z-lock") && clean_pw.map(|p| p.len() < 4).unwrap_or(true) {
        return Err("Password must be at least 4 characters".to_string());
    }

    let dest_dir = out_dir.unwrap_or_else(|| first.parent().unwrap_or_else(|| Path::new(".")));
    let base_name = if inputs.len() > 1 {
        "Archive".to_string()
    } else {
        first
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or("Archive")
            .to_string()
    };

    let ext = match target {
        "zip" | "zip-lock" => "zip",
        "7z" | "7z-lock" => "7z",
        "tar" => "tar",
        "tar-gz" => "tar.gz",
        "tar-xz" => "tar.xz",
        "tar-zst" => "tar.zst",
        "tar-bz2" => "tar.bz2",
        "cbz" => "cbz",
        _ => "zip",
    };

    let out_url = named_file(dest_dir, &base_name, ext);
    match target {
        "zip" | "cbz" | "zip-lock" => {
            write_zip(inputs, &out_url, clean_pw)?;
            Ok((out_url, None))
        }
        "tar" => {
            write_tar(inputs, &out_url, false)?;
            Ok((out_url, None))
        }
        "tar-gz" => {
            write_tar(inputs, &out_url, true)?;
            Ok((out_url, None))
        }
        "7z" | "7z-lock" => {
            let bin = seven_zip.ok_or_else(|| "7-Zip (7zz) module is required for .7z archives".to_string())?;
            let mut cmd = Command::new(bin);
            cmd.arg("a").arg("-t7z").arg("-mx=9").arg("-mmt=on");
            if let Some(pw) = clean_pw {
                cmd.arg(format!("-p{pw}")).arg("-mhe=on");
            }
            cmd.arg(&out_url);
            for p in inputs {
                cmd.arg(p);
            }
            let status = cmd.status().map_err(|e| e.to_string())?;
            if !status.success() {
                return Err("7-Zip compression failed".to_string());
            }
            Ok((out_url, None))
        }
        "tar-xz" | "tar-bz2" | "tar-zst" => {
            let flag = match target {
                "tar-xz" => "-cJf",
                "tar-bz2" => "-cjf",
                _ => "--zstd",
            };
            let mut cmd = Command::new("tar");
            if target == "tar-zst" {
                cmd.arg("--zstd").arg("-cf").arg(&out_url);
            } else {
                cmd.arg(flag).arg(&out_url);
            }
            for p in inputs {
                if let (Some(parent), Some(name)) = (p.parent(), p.file_name()) {
                    cmd.arg("-C").arg(parent).arg(name);
                }
            }
            let status = cmd.status().map_err(|e| e.to_string())?;
            if !status.success() {
                return Err(format!("Could not create .{ext} archive with system tar"));
            }
            Ok((out_url, None))
        }
        _ => Err(format!("Unknown archive target: {target}")),
    }
}

fn write_zip(inputs: &[PathBuf], out_path: &Path, password: Option<&str>) -> Result<(), String> {
    let file = fs::File::create(out_path).map_err(|e| e.to_string())?;
    let mut zip = ZipWriter::new(file);
    let mut opts = SimpleFileOptions::default()
        .compression_method(CompressionMethod::Deflated)
        .compression_level(Some(9));
    if let Some(pw) = password {
        opts = opts.with_aes_encryption(AesMode::Aes256, pw);
    }

    for root in inputs {
        let base_parent = root.parent().unwrap_or_else(|| Path::new("."));
        if root.is_dir() {
            for entry in WalkDir::new(root).into_iter().flatten() {
                let p = entry.path();
                let rel = p
                    .strip_prefix(base_parent)
                    .unwrap_or(p)
                    .to_string_lossy()
                    .replace('\\', "/");
                if p.is_dir() {
                    let _ = zip.add_directory(format!("{rel}/"), opts.clone());
                } else if p.is_file() {
                    zip.start_file(rel, opts.clone()).map_err(|e| e.to_string())?;
                    let mut f = fs::File::open(p).map_err(|e| e.to_string())?;
                    std::io::copy(&mut f, &mut zip).map_err(|e| e.to_string())?;
                }
            }
        } else if root.is_file() {
            let name = root
                .file_name()
                .and_then(|s| s.to_str())
                .unwrap_or("file")
                .to_string();
            zip.start_file(name, opts.clone()).map_err(|e| e.to_string())?;
            let mut f = fs::File::open(root).map_err(|e| e.to_string())?;
            std::io::copy(&mut f, &mut zip).map_err(|e| e.to_string())?;
        }
    }
    zip.finish().map_err(|e| e.to_string())?;
    Ok(())
}

pub fn compress_package(input: &Path, target: &str, out_dir: Option<&Path>) -> Result<(PathBuf, Option<String>), String> {
    let orig_len = fs::metadata(input).map(|m| m.len()).unwrap_or(0);
    let ext = input.extension().and_then(|e| e.to_str()).unwrap_or("zip").to_lowercase();
    let file = fs::File::open(input).map_err(|e| e.to_string())?;
    let mut archive = ZipArchive::new(file).map_err(|e| e.to_string())?;

    let (max_edge, quality): (u32, u8) = match target {
        "cmp-light" => (2400, 86),
        "cmp-balanced" => (1800, 76),
        "cmp-strong" => (1400, 62),
        _ => (1000, 44),
    };

    let out_url = super::unique_file(input, out_dir, "compressed", &ext);
    let out_file = fs::File::create(&out_url).map_err(|e| e.to_string())?;
    let mut writer = ZipWriter::new(out_file);
    let opts = SimpleFileOptions::default()
        .compression_method(CompressionMethod::Deflated)
        .compression_level(Some(9));

    for i in 0..archive.len() {
        let mut entry = archive.by_index(i).map_err(|e| e.to_string())?;
        let name = entry.name().to_string();
        if entry.is_dir() {
            let _ = writer.add_directory(&name, opts.clone());
            continue;
        }
        let mut raw = Vec::new();
        std::io::Read::read_to_end(&mut entry, &mut raw).map_err(|e| e.to_string())?;
        let e_ext = Path::new(&name).extension().and_then(|e| e.to_str()).unwrap_or("").to_lowercase();
        let final_bytes = if matches!(e_ext.as_str(), "jpg" | "jpeg" | "png" | "bmp" | "tiff" | "tif") {
            super::image_engine::compress_embedded_image(&raw, &e_ext, max_edge, quality).unwrap_or(raw)
        } else {
            raw
        };
        writer.start_file(name, opts.clone()).map_err(|e| e.to_string())?;
        writer.write_all(&final_bytes).map_err(|e| e.to_string())?;
    }
    writer.finish().map_err(|e| e.to_string())?;

    let after_len = fs::metadata(&out_url).map(|m| m.len()).unwrap_or(0);
    if orig_len > 0 && (after_len == 0 || after_len >= orig_len) {
        let _ = fs::copy(input, &out_url);
        return Ok((out_url, Some("Already compact".to_string())));
    }
    Ok((out_url, Some("Compressed package with DEFLATE-9".to_string())))
}

fn write_tar(inputs: &[PathBuf], out_path: &Path, gzip: bool) -> Result<(), String> {
    let file = fs::File::create(out_path).map_err(|e| e.to_string())?;
    let writer: Box<dyn Write> = if gzip {
        Box::new(GzEncoder::new(file, Compression::default()))
    } else {
        Box::new(file)
    };
    let mut ar = tar::Builder::new(writer);
    for root in inputs {
        let name = root.file_name().and_then(|s| s.to_str()).unwrap_or("item");
        if root.is_dir() {
            ar.append_dir_all(name, root).map_err(|e| e.to_string())?;
        } else if root.is_file() {
            ar.append_path_with_name(root, name).map_err(|e| e.to_string())?;
        }
    }
    ar.finish().map_err(|e| e.to_string())?;
    Ok(())
}

fn extract(
    input: &Path,
    out_dir: Option<&Path>,
    password: Option<&str>,
    seven_zip: Option<&Path>,
) -> Result<(PathBuf, Option<String>), String> {
    let parent = out_dir.unwrap_or_else(|| input.parent().unwrap_or_else(|| Path::new(".")));
    let base = input.file_stem().and_then(|s| s.to_str()).unwrap_or("Extracted");
    let dest = named_dir(parent, base);
    fs::create_dir_all(&dest).map_err(|e| e.to_string())?;

    let lower = input.file_name().and_then(|s| s.to_str()).unwrap_or("").to_lowercase();
    if lower.ends_with(".zip") || lower.ends_with(".cbz") {
        let file = fs::File::open(input).map_err(|e| e.to_string())?;
        let mut archive = ZipArchive::new(file).map_err(|e| e.to_string())?;
        for i in 0..archive.len() {
            let res = if let Some(pw) = password {
                archive.by_index_decrypt(i, pw.as_bytes())
            } else {
                archive.by_index(i)
            };
            let mut entry = match res {
                Ok(e) => e,
                Err(zip::result::ZipError::UnsupportedArchive(_)) => {
                    return Err("Archive is password-protected".to_string());
                }
                Err(e) => return Err(format!("wrong password or unreadable entry: {e}")),
            };
            let Some(out_rel) = entry.enclosed_name().map(|p| p.to_owned()) else {
                continue;
            };
            let out_path = dest.join(out_rel);
            if entry.is_dir() {
                fs::create_dir_all(&out_path).map_err(|e| e.to_string())?;
            } else {
                if let Some(p) = out_path.parent() {
                    fs::create_dir_all(p).map_err(|e| e.to_string())?;
                }
                let mut out = fs::File::create(&out_path).map_err(|e| e.to_string())?;
                std::io::copy(&mut entry, &mut out).map_err(|e| e.to_string())?;
            }
        }
        return Ok((dest, Some("Extracted".to_string())));
    }

    if lower.ends_with(".tar.gz") || lower.ends_with(".tgz") {
        let file = fs::File::open(input).map_err(|e| e.to_string())?;
        let mut ar = tar::Archive::new(GzDecoder::new(file));
        ar.unpack(&dest).map_err(|e| e.to_string())?;
        return Ok((dest, Some("Extracted".to_string())));
    }

    if lower.ends_with(".tar") {
        let file = fs::File::open(input).map_err(|e| e.to_string())?;
        let mut ar = tar::Archive::new(file);
        ar.unpack(&dest).map_err(|e| e.to_string())?;
        return Ok((dest, Some("Extracted".to_string())));
    }

    if let Some(bin) = seven_zip {
        let mut cmd = Command::new(bin);
        cmd.arg("x").arg("-y").arg(format!("-o{}", dest.display()));
        if let Some(pw) = password {
            cmd.arg(format!("-p{pw}"));
        }
        cmd.arg(input);
        let status = cmd.status().map_err(|e| e.to_string())?;
        if status.success() {
            return Ok((dest, Some("Extracted via 7-Zip".to_string())));
        }
    }

    let status = Command::new("tar")
        .arg("-xf")
        .arg(input)
        .arg("-C")
        .arg(&dest)
        .status()
        .map_err(|e| e.to_string())?;
    if status.success() {
        return Ok((dest, Some("Extracted".to_string())));
    }

    Err("Could not extract archive; install 7-Zip (7zz) in Modules".to_string())
}
