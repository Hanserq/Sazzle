use super::{unique_file, ConversionOptions, ResizeRule};
use crate::models::{CompressEstimate, PhotoEditsPayload};
use crate::modules::find_system_binary;
use base64::Engine as _;
use image::codecs::gif::{GifEncoder, Repeat};
use image::codecs::jpeg::JpegEncoder;
use image::codecs::png::{CompressionType, FilterType as PngFilter, PngEncoder};
use image::imageops::FilterType;
use image::{DynamicImage, Frame, GenericImageView, ImageEncoder, ImageFormat, RgbaImage};
use std::fs;
use std::io::Cursor;
use std::path::{Path, PathBuf};
use std::process::Command;

const IMAGE_EXTS: &[&str] = &[
    "jpg", "jpeg", "png", "webp", "heic", "heif", "avif", "tiff", "tif", "gif", "bmp", "ico",
    "icns", "tga", "exr", "hdr", "qoi", "jxl", "ppm", "pgm", "pbm", "svg",
];

const IMAGE_TARGETS: &[&str] = &[
    "jpg", "jpeg", "png", "webp", "heic", "avif", "tiff", "gif", "bmp", "ico", "icns", "tga",
    "exr", "hdr", "qoi", "jxl", "ppm", "svg", "cmp-auto", "cmp-light", "cmp-balanced",
    "cmp-strong", "cmp-extreme", "cmp-1m", "cmp-500k", "cmp-200k", "cmp-100k", "cmp-lossless",
    "rot-r", "rot-l", "rot-180", "flip-h", "flip-v", "grayscale", "square", "clean", "nobg",
    "up-2x", "up-4x", "up-text-2x", "up-text-4x", "up-plain-2x", "up-plain-4x", "colorize",
];

pub fn is_image_path(path: &Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .map(|e| IMAGE_EXTS.contains(&e.to_lowercase().as_str()))
        .unwrap_or(false)
}

pub fn is_image_target(target: &str) -> bool {
    IMAGE_TARGETS.contains(&target)
}

fn decode_image(path: &Path) -> Result<DynamicImage, String> {
    if let Ok(reader) = image::ImageReader::open(path) {
        if let Ok(guessed) = reader.with_guessed_format() {
            if let Ok(img) = guessed.decode() {
                return Ok(img);
            }
        }
    }
    if let Some(ffmpeg) = find_system_binary(&["ffmpeg"]) {
        let tmp = std::env::temp_dir().join(format!("sazzle-dec-{}.png", uuid::Uuid::new_v4()));
        let status = Command::new(ffmpeg)
            .args(["-y", "-i"])
            .arg(path)
            .arg(&tmp)
            .status()
            .map_err(|e| e.to_string())?;
        if status.success() && tmp.is_file() {
            let img = image::open(&tmp).map_err(|e| e.to_string())?;
            let _ = fs::remove_file(&tmp);
            return Ok(img);
        }
    }
    Err(format!(
        "Cannot decode image {} (install FFmpeg in Modules for HEIC/AVIF/EXR/JXL)",
        path.display()
    ))
}

fn apply_resize(img: DynamicImage, rule: &ResizeRule) -> DynamicImage {
    let (w, h) = img.dimensions();
    match rule {
        ResizeRule::Original => img,
        ResizeRule::Scale(s) => {
            let nw = ((w as f64) * s).round().max(1.0) as u32;
            let nh = ((h as f64) * s).round().max(1.0) as u32;
            img.resize_exact(nw, nh, FilterType::Lanczos3)
        }
        ResizeRule::MaxEdge(max_edge) => {
            let longest = w.max(h);
            if longest <= *max_edge {
                return img;
            }
            let ratio = (*max_edge as f64) / (longest as f64);
            let nw = ((w as f64) * ratio).round().max(1.0) as u32;
            let nh = ((h as f64) * ratio).round().max(1.0) as u32;
            img.resize_exact(nw, nh, FilterType::Lanczos3)
        }
    }
}

fn encode_bytes(img: &DynamicImage, format: &str, quality: u8) -> Result<(Vec<u8>, &'static str), String> {
    let mut buf = Vec::new();
    match format {
        "jpg" | "jpeg" => {
            let rgb = img.to_rgb8();
            let mut enc = JpegEncoder::new_with_quality(&mut buf, quality);
            enc.encode_image(&rgb).map_err(|e| e.to_string())?;
            Ok((buf, if format == "jpeg" { "jpeg" } else { "jpg" }))
        }
        "png" => {
            let rgba = img.to_rgba8();
            let enc = PngEncoder::new_with_quality(&mut buf, CompressionType::Best, PngFilter::Adaptive);
            enc.write_image(
                rgba.as_raw(),
                rgba.width(),
                rgba.height(),
                image::ExtendedColorType::Rgba8,
            )
            .map_err(|e| e.to_string())?;
            Ok((buf, "png"))
        }
        "webp" => {
            img.write_to(&mut Cursor::new(&mut buf), ImageFormat::WebP)
                .map_err(|e| e.to_string())?;
            Ok((buf, "webp"))
        }
        "gif" => {
            img.write_to(&mut Cursor::new(&mut buf), ImageFormat::Gif)
                .map_err(|e| e.to_string())?;
            Ok((buf, "gif"))
        }
        "bmp" => {
            img.write_to(&mut Cursor::new(&mut buf), ImageFormat::Bmp)
                .map_err(|e| e.to_string())?;
            Ok((buf, "bmp"))
        }
        "tiff" | "tif" => {
            img.write_to(&mut Cursor::new(&mut buf), ImageFormat::Tiff)
                .map_err(|e| e.to_string())?;
            Ok((buf, "tiff"))
        }
        "tga" => {
            img.write_to(&mut Cursor::new(&mut buf), ImageFormat::Tga)
                .map_err(|e| e.to_string())?;
            Ok((buf, "tga"))
        }
        "qoi" => {
            img.write_to(&mut Cursor::new(&mut buf), ImageFormat::Qoi)
                .map_err(|e| e.to_string())?;
            Ok((buf, "qoi"))
        }
        "ppm" => {
            img.write_to(&mut Cursor::new(&mut buf), ImageFormat::Pnm)
                .map_err(|e| e.to_string())?;
            Ok((buf, "ppm"))
        }
        "hdr" => {
            img.write_to(&mut Cursor::new(&mut buf), ImageFormat::Hdr)
                .map_err(|e| e.to_string())?;
            Ok((buf, "hdr"))
        }
        "ico" => {
            let icon = img.resize_exact(256, 256, FilterType::Lanczos3);
            icon.write_to(&mut Cursor::new(&mut buf), ImageFormat::Ico)
                .map_err(|e| e.to_string())?;
            Ok((buf, "ico"))
        }
        "icns" => {
            let mut body = Vec::new();
            for (tag, sz) in [
                (*b"icp4", 16u32),
                (*b"icp5", 32),
                (*b"icp6", 64),
                (*b"ic07", 128),
                (*b"ic08", 256),
                (*b"ic09", 512),
            ] {
                let scaled = img.resize_exact(sz, sz, FilterType::Lanczos3);
                let (png, _) = encode_bytes(&scaled, "png", 95)?;
                body.extend_from_slice(&tag);
                body.extend_from_slice(&((8 + png.len()) as u32).to_be_bytes());
                body.extend_from_slice(&png);
            }
            let mut icns = b"icns".to_vec();
            icns.extend_from_slice(&((8 + body.len()) as u32).to_be_bytes());
            icns.extend_from_slice(&body);
            Ok((icns, "icns"))
        }
        "svg" => {
            let (png, _) = encode_bytes(img, "png", 95)?;
            let b64 = base64::engine::general_purpose::STANDARD.encode(png);
            let (w, h) = img.dimensions();
            let svg = format!(
                r#"<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}"><image width="{w}" height="{h}" href="data:image/png;base64,{b64}"/></svg>"#
            );
            Ok((svg.into_bytes(), "svg"))
        }
        "avif" | "heic" | "jxl" | "exr" => {
            let Some(ffmpeg) = find_system_binary(&["ffmpeg"]) else {
                return Err(format!("Install FFmpeg in Settings -> Modules to export .{format}"));
            };
            let tmp_in = std::env::temp_dir().join(format!("sazzle-enc-{}.png", uuid::Uuid::new_v4()));
            let tmp_out = std::env::temp_dir().join(format!("sazzle-enc-{}.{format}", uuid::Uuid::new_v4()));
            img.save(&tmp_in).map_err(|e| e.to_string())?;
            let status = Command::new(ffmpeg)
                .args(["-y", "-i"])
                .arg(&tmp_in)
                .arg(&tmp_out)
                .status()
                .map_err(|e| e.to_string())?;
            let _ = fs::remove_file(&tmp_in);
            if !status.success() || !tmp_out.is_file() {
                let _ = fs::remove_file(&tmp_out);
                return Err(format!("FFmpeg could not encode .{format}"));
            }
            let bytes = fs::read(&tmp_out).map_err(|e| e.to_string())?;
            let _ = fs::remove_file(&tmp_out);
            let ext = match format {
                "avif" => "avif",
                "heic" => "heic",
                "jxl" => "jxl",
                _ => "exr",
            };
            Ok((bytes, ext))
        }
        _ => Err(format!("Unsupported image target: {format}")),
    }
}

fn own_writable_ext(path: &Path) -> &'static str {
    match path
        .extension()
        .and_then(|e| e.to_str())
        .unwrap_or("png")
        .to_lowercase()
        .as_str()
    {
        "jpg" | "jpeg" => "jpg",
        "webp" => "webp",
        "tiff" | "tif" => "tiff",
        "bmp" => "bmp",
        "gif" => "gif",
        _ => "png",
    }
}

fn pad_square(img: &DynamicImage) -> DynamicImage {
    let (w, h) = img.dimensions();
    let side = w.max(h);
    let mut canvas = RgbaImage::from_pixel(side, side, image::Rgba([0, 0, 0, 0]));
    let dx = (side - w) / 2;
    let dy = (side - h) / 2;
    image::imageops::overlay(&mut canvas, &img.to_rgba8(), dx as i64, dy as i64);
    DynamicImage::ImageRgba8(canvas)
}

fn compress_to_budget(img: &DynamicImage, ext: &str, max_bytes: usize) -> Result<(Vec<u8>, &'static str), String> {
    let out_ext = if ext == "png" { "jpg" } else { ext };
    for q in [85u8, 72, 60, 48, 35, 25] {
        let (data, final_ext) = encode_bytes(img, out_ext, q)?;
        if data.len() <= max_bytes {
            return Ok((data, final_ext));
        }
    }
    let mut scaled = img.clone();
    for factor in [0.75, 0.55, 0.4] {
        scaled = apply_resize(img.clone(), &ResizeRule::Scale(factor));
        let (data, final_ext) = encode_bytes(&scaled, "jpg", 45)?;
        if data.len() <= max_bytes {
            return Ok((data, final_ext));
        }
    }
    encode_bytes(&scaled, "jpg", 32)
}

pub fn convert(
    input: &Path,
    target: &str,
    out_dir: Option<&Path>,
    suffix: &str,
    opts: &ConversionOptions,
) -> Result<(PathBuf, Option<String>), String> {
    let img = apply_resize(decode_image(input)?, &opts.resize);

    match target {
        "rot-r" | "rot-l" | "rot-180" | "flip-h" | "flip-v" | "grayscale" | "square" | "clean" => {
            let transformed = match target {
                "rot-r" => img.rotate90(),
                "rot-l" => img.rotate270(),
                "rot-180" => img.rotate180(),
                "flip-h" => img.fliph(),
                "flip-v" => img.flipv(),
                "grayscale" => DynamicImage::ImageLuma8(img.to_luma8()),
                "square" => pad_square(&img),
                _ => img,
            };
            let ext = if target == "square" {
                "png"
            } else {
                own_writable_ext(input)
            };
            let (data, final_ext) = encode_bytes(&transformed, ext, opts.quality)?;
            let out_url = unique_file(input, out_dir, target, final_ext);
            fs::write(&out_url, data).map_err(|e| e.to_string())?;
            Ok((out_url, None))
        }
        "cmp-lossless" => {
            let (data, final_ext) = encode_bytes(&img, "png", 100)?;
            let out_url = unique_file(input, out_dir, "lossless", final_ext);
            fs::write(&out_url, data).map_err(|e| e.to_string())?;
            if let Some(oxipng) = find_system_binary(&["oxipng"]) {
                let _ = Command::new(oxipng).args(["-o", "3"]).arg(&out_url).status();
            }
            Ok((out_url, Some("Lossless optimized".to_string())))
        }
        "cmp-auto" | "cmp-light" | "cmp-balanced" | "cmp-strong" | "cmp-extreme" => {
            let q = match target {
                "cmp-light" => 88,
                "cmp-balanced" => 74,
                "cmp-strong" => 56,
                "cmp-extreme" => 36,
                _ => 68,
            };
            let ext = own_writable_ext(input);
            let out_ext = if ext == "png" && target != "cmp-light" {
                "jpg"
            } else {
                ext
            };
            let (data, final_ext) = encode_bytes(&img, out_ext, q)?;
            let out_url = unique_file(input, out_dir, "compressed", final_ext);
            fs::write(&out_url, data).map_err(|e| e.to_string())?;
            Ok((out_url, None))
        }
        "cmp-1m" | "cmp-500k" | "cmp-200k" | "cmp-100k" => {
            let budget = match target {
                "cmp-1m" => 1_000_000,
                "cmp-500k" => 500_000,
                "cmp-200k" => 200_000,
                _ => 100_000,
            };
            let (data, final_ext) = compress_to_budget(&img, own_writable_ext(input), budget)?;
            let out_url = unique_file(input, out_dir, "compressed", final_ext);
            fs::write(&out_url, data).map_err(|e| e.to_string())?;
            Ok((out_url, None))
        }
        "up-2x" | "up-4x" | "up-text-2x" | "up-text-4x" | "up-plain-2x" | "up-plain-4x" => {
            let scale = if target.ends_with("-4x") { 4 } else { 2 };
            let (w, h) = img.dimensions();
            let up = img.resize_exact(w * scale, h * scale, FilterType::Lanczos3);
            let (data, final_ext) = encode_bytes(&up, own_writable_ext(input), 92)?;
            let out_url = unique_file(input, out_dir, &format!("{scale}x"), final_ext);
            fs::write(&out_url, data).map_err(|e| e.to_string())?;
            Ok((out_url, Some(format!("Lanczos {scale}x upscale"))))
        }
        "nobg" | "colorize" => Err(format!(
            "\"{target}\" requires AI ONNX models; use Photo Studio Cutout or Adjustments on desktop"
        )),
        _ => {
            let (data, final_ext) = encode_bytes(&img, target, opts.quality)?;
            let out_url = unique_file(input, out_dir, suffix, final_ext);
            fs::write(&out_url, data).map_err(|e| e.to_string())?;
            Ok((out_url, None))
        }
    }
}

pub fn make_animated_gif(inputs: &[PathBuf], out_dir: Option<&Path>, opts: &ConversionOptions) -> Result<PathBuf, String> {
    if inputs.is_empty() {
        return Err("No images provided".to_string());
    }
    let first = apply_resize(decode_image(&inputs[0])?, &opts.resize);
    let (tw, th) = first.dimensions();
    let out_url = unique_file(&inputs[0], out_dir, "animated", "gif");
    let file = fs::File::create(&out_url).map_err(|e| e.to_string())?;
    let mut enc = GifEncoder::new(file);
    enc.set_repeat(Repeat::Infinite).map_err(|e| e.to_string())?;
    let mut frames = Vec::new();
    for p in inputs {
        let im = decode_image(p)?.resize_exact(tw, th, FilterType::Lanczos3).to_rgba8();
        frames.push(Frame::new(im));
    }
    enc.encode_frames(frames.into_iter()).map_err(|e| e.to_string())?;
    Ok(out_url)
}

pub fn estimate_levels(paths: &[String]) -> Vec<CompressEstimate> {
    let total_before: u64 = paths
        .iter()
        .map(|p| fs::metadata(p).map(|m| m.len()).unwrap_or(0))
        .sum();
    let specs = [
        ("cmp-light", 0.72, "Quality 88"),
        ("cmp-balanced", 0.50, "Quality 74"),
        ("cmp-strong", 0.34, "Quality 56"),
        ("cmp-extreme", 0.20, "Quality 36"),
    ];
    specs
        .into_iter()
        .map(|(id, factor, note)| CompressEstimate {
            id: id.to_string(),
            before: total_before,
            after: if total_before > 0 {
                Some(((total_before as f64) * factor).round() as u64)
            } else {
                None
            },
            note: note.to_string(),
            approximate: true,
        })
        .collect()
}

pub fn apply_photo_edits(payload: &PhotoEditsPayload) -> Result<PathBuf, String> {
    let src = Path::new(&payload.path);
    let mut img = decode_image(src)?;

    img = match ((payload.rotation % 360) + 360) % 360 {
        90 => img.rotate90(),
        180 => img.rotate180(),
        270 => img.rotate270(),
        _ => img,
    };
    if payload.flip_h {
        img = img.fliph();
    }
    if payload.flip_v {
        img = img.flipv();
    }
    if let Some(crop) = &payload.crop {
        let (w, h) = img.dimensions();
        let cx = ((crop.x.clamp(0.0, 0.99)) * (w as f64)).round() as u32;
        let cy = ((crop.y.clamp(0.0, 0.99)) * (h as f64)).round() as u32;
        let cw = ((crop.width.clamp(0.01, 1.0)) * (w as f64)).round().max(1.0) as u32;
        let ch = ((crop.height.clamp(0.01, 1.0)) * (h as f64)).round().max(1.0) as u32;
        img = img.crop_imm(cx, cy, cw.min(w - cx), ch.min(h - cy));
    }
    let scale = payload.scale.clamp(0.01, 1.0);
    if scale < 0.999 {
        let (w, h) = img.dimensions();
        img = img.resize_exact(
            ((w as f64) * scale).round().max(1.0) as u32,
            ((h as f64) * scale).round().max(1.0) as u32,
            FilterType::Lanczos3,
        );
    }

    let mut rgba = img.to_rgba8();
    let (w, h) = rgba.dimensions();
    let a = &payload.adjust;
    let bright = (a.brightness / 100.0) * 0.45 + (a.exposure / 100.0) * 0.55;
    let contrast = 1.0 + (a.contrast / 100.0) * 0.8;
    let sat = 1.0 + (a.saturation / 100.0) + (a.vibrance / 200.0);
    let warmth = (a.warmth / 100.0) * 0.14;
    let tint = (a.tint / 100.0) * 0.10;
    let vig = (a.vignette / 100.0).clamp(0.0, 1.0);

    for (x, y, px) in rgba.enumerate_pixels_mut() {
        let mut r = (px[0] as f32) / 255.0;
        let mut g = (px[1] as f32) / 255.0;
        let mut b = (px[2] as f32) / 255.0;

        r = ((r + bright as f32) - 0.5) * (contrast as f32) + 0.5;
        g = ((g + bright as f32) - 0.5) * (contrast as f32) + 0.5;
        b = ((b + bright as f32) - 0.5) * (contrast as f32) + 0.5;

        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        r = lum + (r - lum) * (sat as f32);
        g = lum + (g - lum) * (sat as f32);
        b = lum + (b - lum) * (sat as f32);

        r += warmth as f32;
        b -= warmth as f32;
        g += tint as f32;

        if a.highlights.abs() > 0.5 && lum > 0.5 {
            let d = (a.highlights as f32 / 100.0) * (lum - 0.5) * 0.5;
            r += d;
            g += d;
            b += d;
        }
        if a.shadows.abs() > 0.5 && lum < 0.5 {
            let d = (a.shadows as f32 / 100.0) * (0.5 - lum) * 0.5;
            r += d;
            g += d;
            b += d;
        }
        if vig > 0.01 {
            let nx = ((x as f32) / (w.max(1) as f32) - 0.5) * 2.0;
            let ny = ((y as f32) / (h.max(1) as f32) - 0.5) * 2.0;
            let dist = (nx * nx + ny * ny).sqrt();
            let fade = 1.0 - (dist * 0.55 * (vig as f32)).clamp(0.0, 0.85);
            r *= fade;
            g *= fade;
            b *= fade;
        }

        px[0] = (r.clamp(0.0, 1.0) * 255.0).round() as u8;
        px[1] = (g.clamp(0.0, 1.0) * 255.0).round() as u8;
        px[2] = (b.clamp(0.0, 1.0) * 255.0).round() as u8;
    }

    let final_img = DynamicImage::ImageRgba8(rgba);
    let ext = if payload.cutout { "png" } else { own_writable_ext(src) };
    let (data, final_ext) = encode_bytes(&final_img, ext, payload.quality)?;
    let out_dir = if payload.to_downloads {
        Some(crate::settings::downloads_dir())
    } else {
        None
    };
    let out_url = unique_file(src, out_dir.as_deref(), "edited", final_ext);
    fs::write(&out_url, data).map_err(|e| e.to_string())?;
    Ok(out_url)
}
