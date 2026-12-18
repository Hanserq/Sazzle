use super::{unique_file, ConversionOptions, ResizeRule};
use crate::models::{
    CompressEstimate, HealSpotPayload, PhotoAdjust, PhotoEditsPayload, SelectivePointPayload,
    ToneCurvePayload,
};
use crate::modules::find_system_binary;
use base64::Engine as _;
use image::codecs::gif::{GifDecoder, GifEncoder, Repeat};
use image::codecs::jpeg::JpegEncoder;
use image::codecs::png::{CompressionType, FilterType as PngFilter, PngEncoder};
use image::imageops::FilterType;
use image::{
    AnimationDecoder, DynamicImage, Frame, GenericImageView, ImageEncoder, ImageFormat, Rgba,
    RgbaImage,
};
use std::fs;
use std::io::{BufReader, Cursor};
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

fn has_meaningful_alpha(img: &DynamicImage) -> bool {
    if !img.color().has_alpha() {
        return false;
    }
    let rgba = img.to_rgba8();
    rgba.pixels().any(|p| p[3] < 252)
}

fn composite_white_rgb(img: &DynamicImage) -> image::RgbImage {
    let rgba = img.to_rgba8();
    let (w, h) = rgba.dimensions();
    let mut rgb = image::RgbImage::new(w, h);
    for (x, y, px) in rgba.enumerate_pixels() {
        let a = (px[3] as f32) / 255.0;
        let inv = 1.0 - a;
        let r = ((px[0] as f32) * a + 255.0 * inv).round().clamp(0.0, 255.0) as u8;
        let g = ((px[1] as f32) * a + 255.0 * inv).round().clamp(0.0, 255.0) as u8;
        let b = ((px[2] as f32) * a + 255.0 * inv).round().clamp(0.0, 255.0) as u8;
        rgb.put_pixel(x, y, image::Rgb([r, g, b]));
    }
    rgb
}

fn quantize_rgba_levels(img: &DynamicImage, levels: u8) -> DynamicImage {
    let levels_f = (levels.max(2) - 1) as f32;
    let mut rgba = img.to_rgba8();
    for px in rgba.pixels_mut() {
        for c in 0..3 {
            let norm = (px[c] as f32) / 255.0;
            let q = (norm * levels_f).round() / levels_f;
            px[c] = (q * 255.0).round().clamp(0.0, 255.0) as u8;
        }
        if px[3] > 0 && px[3] < 255 {
            let a_levels = (levels.max(4) - 1) as f32;
            let an = (px[3] as f32) / 255.0;
            px[3] = (((an * a_levels).round() / a_levels) * 255.0)
                .round()
                .clamp(0.0, 255.0) as u8;
        }
    }
    DynamicImage::ImageRgba8(rgba)
}

fn optimize_png_with_oxipng(path: &Path) {
    if let Some(oxipng) = find_system_binary(&["oxipng"]) {
        let _ = Command::new(oxipng).args(["-o", "3", "--quiet"]).arg(path).status();
    }
}

fn encode_bytes(img: &DynamicImage, format: &str, quality: u8) -> Result<(Vec<u8>, &'static str), String> {
    let mut buf = Vec::new();
    match format {
        "jpg" | "jpeg" => {
            let rgb = if img.color().has_alpha() {
                composite_white_rgb(img)
            } else {
                img.to_rgb8()
            };
            let mut enc = JpegEncoder::new_with_quality(&mut buf, quality.clamp(5, 100));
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
            if quality < 95 {
                if let Some(ffmpeg) = find_system_binary(&["ffmpeg"]) {
                    let tmp_in = std::env::temp_dir().join(format!("sazzle-webp-{}.png", uuid::Uuid::new_v4()));
                    let tmp_out = std::env::temp_dir().join(format!("sazzle-webp-{}.webp", uuid::Uuid::new_v4()));
                    if img.save(&tmp_in).is_ok() {
                        let status = Command::new(&ffmpeg)
                            .args(["-y", "-i"])
                            .arg(&tmp_in)
                            .args(["-c:v", "libwebp", "-quality", &quality.to_string()])
                            .arg(&tmp_out)
                            .status();
                        let _ = fs::remove_file(&tmp_in);
                        if matches!(status, Ok(s) if s.success()) && tmp_out.is_file() {
                            let bytes = fs::read(&tmp_out).map_err(|e| e.to_string())?;
                            let _ = fs::remove_file(&tmp_out);
                            return Ok((bytes, "webp"));
                        }
                        let _ = fs::remove_file(&tmp_out);
                    }
                }
            }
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

pub fn compress_embedded_image(raw: &[u8], ext: &str, max_edge: u32, quality: u8) -> Result<Vec<u8>, String> {
    let img = image::load_from_memory(raw).map_err(|e| e.to_string())?;
    let resized = if max_edge > 0 {
        apply_resize(img, &ResizeRule::MaxEdge(max_edge))
    } else {
        img
    };
    let lower = ext.to_lowercase();
    let keep_png = (lower == "png") && has_meaningful_alpha(&resized);
    let candidate = if keep_png {
        let q_img = if quality < 80 {
            let levels = if quality < 55 { 16 } else { 32 };
            quantize_rgba_levels(&resized, levels)
        } else {
            resized
        };
        encode_bytes(&q_img, "png", quality)?.0
    } else if lower == "webp" {
        let (webp, _) = encode_bytes(&resized, "webp", quality)?;
        let (jpg, _) = encode_bytes(&resized, "jpg", quality)?;
        if webp.len() <= jpg.len() { webp } else { jpg }
    } else {
        encode_bytes(&resized, "jpg", quality)?.0
    };
    if candidate.len() >= raw.len() {
        Ok(raw.to_vec())
    } else {
        Ok(candidate)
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
    let mut canvas = RgbaImage::from_pixel(side, side, Rgba([0, 0, 0, 0]));
    let dx = (side - w) / 2;
    let dy = (side - h) / 2;
    image::imageops::overlay(&mut canvas, &img.to_rgba8(), dx as i64, dy as i64);
    DynamicImage::ImageRgba8(canvas)
}

fn compress_to_budget(img: &DynamicImage, ext: &str, max_bytes: usize) -> Result<(Vec<u8>, &'static str), String> {
    let alpha = has_meaningful_alpha(img);
    if alpha && ext == "png" {
        for levels in [64u8, 32, 16, 8] {
            let q = quantize_rgba_levels(img, levels);
            let (data, final_ext) = encode_bytes(&q, "png", 80)?;
            if data.len() <= max_bytes {
                return Ok((data, final_ext));
            }
        }
        for factor in [0.8, 0.65, 0.5, 0.35] {
            let scaled = apply_resize(img.clone(), &ResizeRule::Scale(factor));
            let q = quantize_rgba_levels(&scaled, 16);
            let (data, final_ext) = encode_bytes(&q, "png", 70)?;
            if data.len() <= max_bytes {
                return Ok((data, final_ext));
            }
        }
    }

    let out_ext = if ext == "png" || ext == "bmp" || ext == "tiff" {
        "jpg"
    } else {
        ext
    };
    for q in [85u8, 72, 60, 48, 35, 25] {
        let (data, final_ext) = encode_bytes(img, out_ext, q)?;
        if data.len() <= max_bytes {
            return Ok((data, final_ext));
        }
    }
    let mut scaled = img.clone();
    for factor in [0.75, 0.55, 0.4, 0.25] {
        scaled = apply_resize(img.clone(), &ResizeRule::Scale(factor));
        let (data, final_ext) = encode_bytes(&scaled, "jpg", 42)?;
        if data.len() <= max_bytes {
            return Ok((data, final_ext));
        }
    }
    encode_bytes(&scaled, "jpg", 28)
}

fn try_compress_animated_gif(
    input: &Path,
    target: &str,
    out_dir: Option<&Path>,
    opts: &ConversionOptions,
) -> Option<Result<(PathBuf, Option<String>), String>> {
    let ext = input.extension().and_then(|e| e.to_str()).unwrap_or("").to_lowercase();
    if ext != "gif" {
        return None;
    }
    let file = fs::File::open(input).ok()?;
    let dec = GifDecoder::new(BufReader::new(file)).ok()?;
    let frames = dec.into_frames().collect_frames().ok()?;
    if frames.len() <= 1 {
        return None;
    }

    let orig_len = fs::metadata(input).map(|m| m.len()).unwrap_or(0);
    let out_url = unique_file(input, out_dir, "compressed", "gif");

    let (max_edge, max_colors, speed) = match target {
        "cmp-light" => (1280u32, 192u32, 10i32),
        "cmp-balanced" => (960, 128, 14),
        "cmp-strong" => (720, 80, 18),
        "cmp-extreme" => (512, 48, 22),
        _ => (960, 128, 14),
    };

    if let Some(ffmpeg) = find_system_binary(&["ffmpeg"]) {
        let vf = format!(
            "scale='min({max_edge},iw)':-1:flags=lanczos,split[s0][s1];[s0]palettegen=max_colors={max_colors}:stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=4"
        );
        let status = Command::new(ffmpeg)
            .args(["-y", "-i"])
            .arg(input)
            .args(["-vf", &vf])
            .arg(&out_url)
            .status();
        if matches!(status, Ok(s) if s.success()) && out_url.is_file() {
            let new_len = fs::metadata(&out_url).map(|m| m.len()).unwrap_or(0);
            if new_len > 0 && (orig_len == 0 || new_len < orig_len) {
                return Some(Ok((out_url, Some("Compressed animated GIF".to_string()))));
            }
        }
    }

    let levels = match target {
        "cmp-light" => 32u8,
        "cmp-balanced" => 16,
        "cmp-strong" => 10,
        _ => 6,
    };
    let mut new_frames = Vec::with_capacity(frames.len());
    for frame in frames {
        let delay = frame.delay();
        let dyn_frame = DynamicImage::ImageRgba8(frame.into_buffer());
        let resized = match &opts.resize {
            ResizeRule::Original => apply_resize(dyn_frame, &ResizeRule::MaxEdge(max_edge)),
            rule => apply_resize(dyn_frame, rule),
        };
        let quant = quantize_rgba_levels(&resized, levels).to_rgba8();
        new_frames.push(Frame::from_parts(quant, 0, 0, delay));
    }

    let out_file = match fs::File::create(&out_url) {
        Ok(f) => f,
        Err(e) => return Some(Err(e.to_string())),
    };
    let mut enc = GifEncoder::new_with_speed(out_file, speed);
    let _ = enc.set_repeat(Repeat::Infinite);
    if let Err(e) = enc.encode_frames(new_frames.into_iter()) {
        return Some(Err(e.to_string()));
    }
    let after_len = fs::metadata(&out_url).map(|m| m.len()).unwrap_or(0);
    if orig_len > 0 && after_len >= orig_len {
        let _ = fs::copy(input, &out_url);
        return Some(Ok((out_url, Some("Already compact GIF".to_string()))));
    }
    Some(Ok((out_url, Some("Compressed animated GIF".to_string()))))
}

pub fn convert(
    input: &Path,
    target: &str,
    out_dir: Option<&Path>,
    suffix: &str,
    opts: &ConversionOptions,
) -> Result<(PathBuf, Option<String>), String> {
    if matches!(
        target,
        "cmp-auto" | "cmp-light" | "cmp-balanced" | "cmp-strong" | "cmp-extreme"
    ) {
        if let Some(gif_res) = try_compress_animated_gif(input, target, out_dir, opts) {
            return gif_res;
        }
    }

    let decoded = decode_image(input)?;
    let img = apply_resize(decoded, &opts.resize);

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
            let orig_ext = own_writable_ext(input);
            let target_ext = if orig_ext == "webp" { "webp" } else { "png" };
            let (data, final_ext) = encode_bytes(&img, target_ext, 100)?;
            let out_url = unique_file(input, out_dir, "lossless", final_ext);
            fs::write(&out_url, data).map_err(|e| e.to_string())?;
            if final_ext == "png" {
                optimize_png_with_oxipng(&out_url);
            }
            let orig_len = fs::metadata(input).map(|m| m.len()).unwrap_or(0);
            let after_len = fs::metadata(&out_url).map(|m| m.len()).unwrap_or(0);
            if orig_len > 0 && after_len >= orig_len && final_ext == orig_ext {
                let _ = fs::copy(input, &out_url);
                return Ok((out_url, Some("Already lossless-optimal".to_string())));
            }
            Ok((out_url, Some("Lossless optimized".to_string())))
        }
        "cmp-auto" | "cmp-light" | "cmp-balanced" | "cmp-strong" | "cmp-extreme" => {
            let orig_len = fs::metadata(input).map(|m| m.len()).unwrap_or(0);
            let ext = own_writable_ext(input);
            let alpha = has_meaningful_alpha(&img);

            let (q, max_dim, png_levels) = match target {
                "cmp-light" => (86u8, None, 64u8),
                "cmp-balanced" => (72u8, None, 32u8),
                "cmp-strong" => (54u8, Some(2400u32), 16u8),
                "cmp-extreme" => (34u8, Some(1600u32), 8u8),
                _ => (68u8, None, 32u8),
            };

            let work_img = match (&opts.resize, max_dim) {
                (ResizeRule::Original, Some(edge)) => apply_resize(img, &ResizeRule::MaxEdge(edge)),
                _ => img,
            };

            let (mut best_data, mut best_ext) = if alpha && ext == "png" {
                let q_img = if target == "cmp-light" {
                    work_img.clone()
                } else {
                    quantize_rgba_levels(&work_img, png_levels)
                };
                encode_bytes(&q_img, "png", q)?
            } else if ext == "png" && target != "cmp-light" {
                let (jpg, jext) = encode_bytes(&work_img, "jpg", q)?;
                let (png, pext) = encode_bytes(&quantize_rgba_levels(&work_img, png_levels), "png", q)?;
                if png.len() < jpg.len() { (png, pext) } else { (jpg, jext) }
            } else if ext == "webp" {
                let (webp, wext) = encode_bytes(&work_img, "webp", q)?;
                let (jpg, jext) = encode_bytes(&work_img, "jpg", q)?;
                if webp.len() <= jpg.len() { (webp, wext) } else { (jpg, jext) }
            } else {
                encode_bytes(&work_img, if ext == "bmp" || ext == "tiff" { "jpg" } else { ext }, q)?
            };

            if orig_len > 0 && best_data.len() as u64 >= orig_len && best_ext == "jpg" && q > 28 {
                if let Ok((smaller, sext)) = encode_bytes(&work_img, "jpg", (q - 16).max(24)) {
                    if smaller.len() < best_data.len() {
                        best_data = smaller;
                        best_ext = sext;
                    }
                }
            }

            let out_url = unique_file(input, out_dir, "compressed", best_ext);
            fs::write(&out_url, &best_data).map_err(|e| e.to_string())?;
            if best_ext == "png" {
                optimize_png_with_oxipng(&out_url);
            }
            let final_len = fs::metadata(&out_url).map(|m| m.len()).unwrap_or(0);
            if orig_len > 0 && final_len >= orig_len && matches!(opts.resize, ResizeRule::Original) && best_ext == ext {
                let _ = fs::copy(input, &out_url);
                return Ok((out_url, Some("Already compact".to_string())));
            }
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
            if final_ext == "png" {
                optimize_png_with_oxipng(&out_url);
            }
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
    let mut total_before = 0u64;
    let mut est_light = 0.0f64;
    let mut est_bal = 0.0f64;
    let mut est_str = 0.0f64;
    let mut est_ext = 0.0f64;
    let mut kind_tag = "image";

    for p in paths {
        let sz = fs::metadata(p).map(|m| m.len()).unwrap_or(0);
        total_before += sz;
        let ext = Path::new(p)
            .extension()
            .and_then(|e| e.to_str())
            .unwrap_or("")
            .to_lowercase();
        let (fl, fb, fs_r, fe, tag) = match ext.as_str() {
            "pdf" => (0.76, 0.55, 0.38, 0.24, "pdf"),
            "zip" | "cbz" | "docx" | "xlsx" | "pptx" | "epub" | "odt" => {
                (0.84, 0.68, 0.52, 0.38, "package")
            }
            "gif" => (0.78, 0.58, 0.40, 0.26, "gif"),
            "mp4" | "mov" | "mkv" | "webm" | "avi" | "m4v" => {
                (0.66, 0.44, 0.28, 0.16, "video")
            }
            "mp3" | "wav" | "m4a" | "flac" | "ogg" | "opus" | "aac" => {
                (0.70, 0.48, 0.32, 0.20, "audio")
            }
            _ => (0.72, 0.50, 0.32, 0.18, "image"),
        };
        if paths.len() == 1 || kind_tag == "image" {
            kind_tag = tag;
        }
        let s = sz as f64;
        est_light += s * fl;
        est_bal += s * fb;
        est_str += s * fs_r;
        est_ext += s * fe;
    }

    let notes = match kind_tag {
        "pdf" => ("300 DPI / high detail", "180 DPI balanced", "120 DPI compact", "85 DPI smallest"),
        "package" => ("DEFLATE-9 + 2400px", "DEFLATE-9 + 1800px", "DEFLATE-9 + 1400px", "DEFLATE-9 + 1000px"),
        "gif" => ("1280px / 192 colors", "960px / 128 colors", "720px / 80 colors", "512px / 48 colors"),
        "video" => ("H.264 CRF 22", "H.264 CRF 26", "H.264 CRF 30", "CRF 34 / 720p"),
        "audio" => ("AAC 192 kbps", "AAC 128 kbps", "AAC 96 kbps", "AAC 64 kbps"),
        _ => ("Quality 86 / alpha safe", "Quality 72 / smart JPEG", "Quality 54 / <=2400px", "Quality 34 / <=1600px"),
    };

    [
        ("cmp-light", est_light, notes.0),
        ("cmp-balanced", est_bal, notes.1),
        ("cmp-strong", est_str, notes.2),
        ("cmp-extreme", est_ext, notes.3),
    ]
    .into_iter()
    .map(|(id, after_f, note)| CompressEstimate {
        id: id.to_string(),
        before: total_before,
        after: if total_before > 0 {
            Some(after_f.round() as u64)
        } else {
            None
        },
        note: note.to_string(),
        approximate: true,
    })
    .collect()
}

fn sample_bilinear(src: &RgbaImage, sx: f32, sy: f32) -> [f32; 4] {
    let (w, h) = src.dimensions();
    let x = sx.clamp(0.0, (w - 1) as f32);
    let y = sy.clamp(0.0, (h - 1) as f32);
    let x0 = x.floor() as u32;
    let y0 = y.floor() as u32;
    let x1 = (x0 + 1).min(w - 1);
    let y1 = (y0 + 1).min(h - 1);
    let fx = x - (x0 as f32);
    let fy = y - (y0 as f32);
    let p00 = src.get_pixel(x0, y0).0;
    let p10 = src.get_pixel(x1, y0).0;
    let p01 = src.get_pixel(x0, y1).0;
    let p11 = src.get_pixel(x1, y1).0;
    let mut out = [0.0f32; 4];
    for c in 0..4 {
        let top = (p00[c] as f32) * (1.0 - fx) + (p10[c] as f32) * fx;
        let bot = (p01[c] as f32) * (1.0 - fx) + (p11[c] as f32) * fx;
        out[c] = (top * (1.0 - fy) + bot * fy) / 255.0;
    }
    out
}

fn apply_geometry_warp(img: DynamicImage, straighten_deg: f64, pv: f64, ph: f64) -> DynamicImage {
    if straighten_deg.abs() < 0.05 && pv.abs() < 0.2 && ph.abs() < 0.2 {
        return img;
    }
    let src = img.to_rgba8();
    let (w, h) = src.dimensions();
    if w < 2 || h < 2 {
        return DynamicImage::ImageRgba8(src);
    }
    let mut dst = RgbaImage::new(w, h);
    let rad = (-straighten_deg as f32).to_radians();
    let cos_a = rad.cos();
    let sin_a = rad.sin();
    let zoom = if straighten_deg.abs() >= 0.05 {
        let aspect = (w as f32) / (h as f32);
        let z1 = cos_a.abs() + sin_a.abs() * aspect;
        let z2 = cos_a.abs() + sin_a.abs() / aspect.max(0.1);
        z1.max(z2).max(1.0)
    } else {
        1.0
    };
    let kv = (pv as f32 / 100.0) * 0.35;
    let kh = (ph as f32 / 100.0) * 0.35;
    let cx = (w as f32) * 0.5;
    let cy = (h as f32) * 0.5;

    for y in 0..h {
        let ny = ((y as f32) - cy) / cy.max(1.0);
        for x in 0..w {
            let nx = ((x as f32) - cx) / cx.max(1.0);
            let denom = (1.0 + kv * ny + kh * nx).max(0.35);
            let px = (nx / denom) / zoom;
            let py = (ny / denom) / zoom;
            let rx = (px * cos_a - py * sin_a) * cx + cx;
            let ry = (px * sin_a + py * cos_a) * cy + cy;
            let s = sample_bilinear(&src, rx, ry);
            dst.put_pixel(
                x,
                y,
                Rgba([
                    (s[0] * 255.0).round().clamp(0.0, 255.0) as u8,
                    (s[1] * 255.0).round().clamp(0.0, 255.0) as u8,
                    (s[2] * 255.0).round().clamp(0.0, 255.0) as u8,
                    (s[3] * 255.0).round().clamp(0.0, 255.0) as u8,
                ]),
            );
        }
    }
    DynamicImage::ImageRgba8(dst)
}

fn apply_heal_spots(rgba: &mut RgbaImage, spots: &[HealSpotPayload]) {
    if spots.is_empty() {
        return;
    }
    let (w, h) = rgba.dimensions();
    if w == 0 || h == 0 {
        return;
    }
    let snapshot = rgba.clone();
    let min_dim = w.min(h) as f32;

    for spot in spots {
        let tx = (spot.x as f32) * (w as f32);
        let ty = (spot.y as f32) * (h as f32);
        let sx_base = (spot.source_x as f32) * (w as f32);
        let sy_base = (spot.source_y as f32) * (h as f32);
        let rad_px = (spot.radius as f32 * min_dim).clamp(3.0, min_dim * 0.35);
        let x0 = (tx - rad_px).floor().max(0.0) as u32;
        let x1 = (tx + rad_px).ceil().min((w - 1) as f32) as u32;
        let y0 = (ty - rad_px).floor().max(0.0) as u32;
        let y1 = (ty + rad_px).ceil().min((h - 1) as f32) as u32;

        for y in y0..=y1 {
            for x in x0..=x1 {
                let dx = (x as f32) - tx;
                let dy = (y as f32) - ty;
                let dist = (dx * dx + dy * dy).sqrt();
                if dist > rad_px {
                    continue;
                }
                let t = 1.0 - (dist / rad_px);
                let weight = t * t * (3.0 - 2.0 * t);
                let s_px = sample_bilinear(&snapshot, sx_base + dx, sy_base + dy);
                let dst = rgba.get_pixel_mut(x, y);
                for c in 0..3 {
                    let orig = (dst[c] as f32) / 255.0;
                    let blended = orig * (1.0 - weight) + s_px[c] * weight;
                    dst[c] = (blended * 255.0).round().clamp(0.0, 255.0) as u8;
                }
            }
        }
    }
}

fn box_blur_rgb(rgba: &RgbaImage, radius: usize) -> Vec<[f32; 3]> {
    let w = rgba.width() as usize;
    let h = rgba.height() as usize;
    let len = w * h;
    let mut temp = vec![[0.0f32; 3]; len];
    let mut out = vec![[0.0f32; 3]; len];
    if w == 0 || h == 0 || radius == 0 {
        for (i, p) in rgba.pixels().enumerate() {
            out[i] = [p[0] as f32 / 255.0, p[1] as f32 / 255.0, p[2] as f32 / 255.0];
        }
        return out;
    }

    let raw = rgba.as_raw();
    let div = (radius * 2 + 1) as f32;

    for y in 0..h {
        let row = y * w;
        let mut acc = [0.0f32; 3];
        for k in -(radius as isize)..=(radius as isize) {
            let x = k.clamp(0, (w - 1) as isize) as usize;
            let base = (row + x) * 4;
            acc[0] += (raw[base] as f32) / 255.0;
            acc[1] += (raw[base + 1] as f32) / 255.0;
            acc[2] += (raw[base + 2] as f32) / 255.0;
        }
        for x in 0..w {
            temp[row + x] = [acc[0] / div, acc[1] / div, acc[2] / div];
            let x_out = (x as isize - radius as isize).clamp(0, (w - 1) as isize) as usize;
            let x_in = (x as isize + radius as isize + 1).clamp(0, (w - 1) as isize) as usize;
            let bo = (row + x_out) * 4;
            let bi = (row + x_in) * 4;
            acc[0] += ((raw[bi] as f32) - (raw[bo] as f32)) / 255.0;
            acc[1] += ((raw[bi + 1] as f32) - (raw[bo + 1] as f32)) / 255.0;
            acc[2] += ((raw[bi + 2] as f32) - (raw[bo + 2] as f32)) / 255.0;
        }
    }

    for x in 0..w {
        let mut acc = [0.0f32; 3];
        for k in -(radius as isize)..=(radius as isize) {
            let y = k.clamp(0, (h - 1) as isize) as usize;
            let p = temp[y * w + x];
            acc[0] += p[0];
            acc[1] += p[1];
            acc[2] += p[2];
        }
        for y in 0..h {
            out[y * w + x] = [acc[0] / div, acc[1] / div, acc[2] / div];
            let y_out = (y as isize - radius as isize).clamp(0, (h - 1) as isize) as usize;
            let y_in = (y as isize + radius as isize + 1).clamp(0, (h - 1) as isize) as usize;
            let po = temp[y_out * w + x];
            let pi = temp[y_in * w + x];
            acc[0] += pi[0] - po[0];
            acc[1] += pi[1] - po[1];
            acc[2] += pi[2] - po[2];
        }
    }
    out
}

fn build_tone_curve_lut(curve: &ToneCurvePayload) -> [f32; 256] {
    let pts = [
        (0.0f32 + (curve.blacks as f32 / 100.0) * 0.25).clamp(0.0, 0.45),
        (0.25f32 + (curve.shadows as f32 / 100.0) * 0.22).clamp(0.02, 0.7),
        (0.50f32 + (curve.midtones as f32 / 100.0) * 0.25).clamp(0.08, 0.92),
        (0.75f32 + (curve.highlights as f32 / 100.0) * 0.22).clamp(0.3, 0.98),
        (1.0f32 + (curve.whites as f32 / 100.0) * 0.25).clamp(0.55, 1.0),
    ];
    let mut lut = [0.0f32; 256];
    for i in 0..256 {
        let t = (i as f32) / 255.0;
        let scaled = t * 4.0;
        let seg = (scaled.floor() as usize).min(3);
        let u = scaled - (seg as f32);
        let p0 = if seg == 0 { pts[0] } else { pts[seg - 1] };
        let p1 = pts[seg];
        let p2 = pts[seg + 1];
        let p3 = if seg + 2 >= pts.len() { pts[4] } else { pts[seg + 2] };
        let u2 = u * u;
        let u3 = u2 * u;
        let val = 0.5
            * ((2.0 * p1)
                + (-p0 + p2) * u
                + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * u2
                + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * u3);
        lut[i] = val.clamp(0.0, 1.0);
    }
    lut
}

fn eval_lut(lut: &[f32; 256], v: f32) -> f32 {
    let f = v.clamp(0.0, 1.0) * 255.0;
    let i0 = (f.floor() as usize).min(255);
    let i1 = (i0 + 1).min(255);
    let frac = f - (i0 as f32);
    lut[i0] * (1.0 - frac) + lut[i1] * frac
}

fn rgb_to_hsl(r: f32, g: f32, b: f32) -> (f32, f32, f32) {
    let max = r.max(g).max(b);
    let min = r.min(g).min(b);
    let l = (max + min) * 0.5;
    let d = max - min;
    if d < 1e-5 {
        return (0.0, 0.0, l);
    }
    let s = if l > 0.5 {
        d / (2.0 - max - min).max(1e-5)
    } else {
        d / (max + min).max(1e-5)
    };
    let mut h = if (max - r).abs() < 1e-5 {
        (g - b) / d + if g < b { 6.0 } else { 0.0 }
    } else if (max - g).abs() < 1e-5 {
        (b - r) / d + 2.0
    } else {
        (r - g) / d + 4.0
    };
    h /= 6.0;
    (h * 360.0, s.clamp(0.0, 1.0), l.clamp(0.0, 1.0))
}

fn hue_to_rgb(p: f32, q: f32, mut t: f32) -> f32 {
    if t < 0.0 {
        t += 1.0;
    }
    if t > 1.0 {
        t -= 1.0;
    }
    if t < 1.0 / 6.0 {
        p + (q - p) * 6.0 * t
    } else if t < 0.5 {
        q
    } else if t < 2.0 / 3.0 {
        p + (q - p) * (2.0 / 3.0 - t) * 6.0
    } else {
        p
    }
}

fn hsl_to_rgb(h_deg: f32, s: f32, l: f32) -> (f32, f32, f32) {
    if s < 1e-5 {
        return (l, l, l);
    }
    let h = h_deg.rem_euclid(360.0) / 360.0;
    let q = if l < 0.5 {
        l * (1.0 + s)
    } else {
        l + s - l * s
    };
    let p = 2.0 * l - q;
    (
        hue_to_rgb(p, q, h + 1.0 / 3.0),
        hue_to_rgb(p, q, h),
        hue_to_rgb(p, q, h - 1.0 / 3.0),
    )
}

fn has_hsl_edits(a: &PhotoAdjust) -> bool {
    a.hsl.hue.iter().any(|v| v.abs() > 0.25)
        || a.hsl.saturation.iter().any(|v| v.abs() > 0.25)
        || a.hsl.luminance.iter().any(|v| v.abs() > 0.25)
}

fn apply_hsl_mixer(r: f32, g: f32, b: f32, a: &PhotoAdjust) -> (f32, f32, f32) {
    const CENTERS: [f32; 8] = [0.0, 30.0, 60.0, 120.0, 175.0, 230.0, 275.0, 320.0];
    let (h, s, l) = rgb_to_hsl(r, g, b);
    if s < 0.02 {
        return (r, g, b);
    }
    let mut dh = 0.0f32;
    let mut ds = 0.0f32;
    let mut dl = 0.0f32;
    for i in 0..8 {
        let mut diff = (h - CENTERS[i]).abs();
        if diff > 180.0 {
            diff = 360.0 - diff;
        }
        let width = 42.0f32;
        if diff < width {
            let w = 1.0 - diff / width;
            dh += (a.hsl.hue.get(i).copied().unwrap_or(0.0) as f32) * 0.45 * w;
            ds += (a.hsl.saturation.get(i).copied().unwrap_or(0.0) as f32 / 100.0) * w;
            dl += (a.hsl.luminance.get(i).copied().unwrap_or(0.0) as f32 / 100.0) * 0.35 * w;
        }
    }
    hsl_to_rgb(h + dh, (s * (1.0 + ds)).clamp(0.0, 1.0), (l + dl * (1.0 - (l - 0.5).abs())).clamp(0.0, 1.0))
}

fn fast_hash_noise(x: u32, y: u32) -> f32 {
    let mut n = x.wrapping_mul(374761393).wrapping_add(y.wrapping_mul(668265263));
    n = (n ^ (n >> 13)).wrapping_mul(1274126177);
    let u = (n ^ (n >> 16)) & 0xFFFF;
    ((u as f32) / 65535.0) * 2.0 - 1.0
}

fn sample_selective_refs(rgba: &RgbaImage, points: &[SelectivePointPayload]) -> Vec<[f32; 3]> {
    let (w, h) = rgba.dimensions();
    points
        .iter()
        .map(|pt| {
            let px = ((pt.x * (w as f64)).round() as u32).min(w.saturating_sub(1));
            let py = ((pt.y * (h as f64)).round() as u32).min(h.saturating_sub(1));
            let p = rgba.get_pixel(px, py).0;
            [p[0] as f32 / 255.0, p[1] as f32 / 255.0, p[2] as f32 / 255.0]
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
    img = apply_geometry_warp(img, payload.straighten, payload.perspective_v, payload.perspective_h);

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
    apply_heal_spots(&mut rgba, &payload.heal_spots);

    let (w, h) = rgba.dimensions();
    let a = &payload.adjust;

    let need_detail = a.texture.abs() > 0.5 || a.sharpness > 0.5 || a.noise_reduction > 0.5;
    let need_local = a.clarity.abs() > 0.5 || a.ambiance.abs() > 0.5;
    let blur_small = if need_detail { Some(box_blur_rgb(&rgba, 1)) } else { None };
    let blur_wide = if need_local { Some(box_blur_rgb(&rgba, 4)) } else { None };

    let curve_lut = build_tone_curve_lut(&a.curve);
    let curve_active = a.curve.blacks.abs() > 0.1
        || a.curve.shadows.abs() > 0.1
        || a.curve.midtones.abs() > 0.1
        || a.curve.highlights.abs() > 0.1
        || a.curve.whites.abs() > 0.1;
    let hsl_active = has_hsl_edits(a);

    let exp_mult = 2.0f32.powf((a.exposure as f32 / 100.0) * 1.35);
    let bright = (a.brightness as f32 / 100.0) * 0.36;
    let contrast = 1.0 + (a.contrast as f32 / 100.0) * 0.72;
    let dehaze = a.dehaze as f32 / 100.0;
    let fade = (a.fade as f32 / 100.0).clamp(0.0, 1.0) * 0.22;
    let sat_base = 1.0 + (a.saturation as f32 / 100.0);
    let vib = a.vibrance as f32 / 100.0;
    let warmth = (a.warmth as f32 / 100.0) * 0.14;
    let tint = (a.tint as f32 / 100.0) * 0.10;
    let nr = (a.noise_reduction as f32 / 100.0).clamp(0.0, 1.0);
    let tex = a.texture as f32 / 100.0;
    let sharp = (a.sharpness as f32 / 100.0).clamp(0.0, 1.0) * 1.2;
    let clarity = a.clarity as f32 / 100.0;
    let ambiance = a.ambiance as f32 / 100.0;
    let whites_adj = (a.whites as f32 / 100.0) * 0.25;
    let blacks_adj = (a.blacks as f32 / 100.0) * 0.25;
    let sh_hue = a.shadow_hue as f32;
    let sh_sat = (a.shadow_sat as f32 / 100.0).clamp(0.0, 1.0) * 0.35;
    let hi_hue = a.highlight_hue as f32;
    let hi_sat = (a.highlight_sat as f32 / 100.0).clamp(0.0, 1.0) * 0.35;
    let split_bal = 0.5 + (a.color_balance as f32 / 100.0) * 0.35;
    let vig = (a.vignette as f32 / 100.0).clamp(-1.0, 1.0);
    let vig_mid = (a.vignette_midpoint as f32 / 100.0).clamp(0.05, 0.95);
    let grain = (a.grain as f32 / 100.0).clamp(0.0, 1.0) * 0.14;
    let sel_refs = sample_selective_refs(&rgba, &payload.selective_points);

    let sh_rgb = if sh_sat > 0.005 { hsl_to_rgb(sh_hue, 0.85, 0.5) } else { (0.0, 0.0, 0.0) };
    let hi_rgb = if hi_sat > 0.005 { hsl_to_rgb(hi_hue, 0.85, 0.5) } else { (0.0, 0.0, 0.0) };

    let wu = w as usize;
    let wf = w.max(1) as f32;
    let hf = h.max(1) as f32;

    for (x, y, px) in rgba.enumerate_pixels_mut() {
        let idx = (y as usize) * wu + (x as usize);
        let mut r = (px[0] as f32) / 255.0;
        let mut g = (px[1] as f32) / 255.0;
        let mut b = (px[2] as f32) / 255.0;

        if let Some(bs) = &blur_small {
            let m = bs[idx];
            if nr > 0.01 {
                let diff = ((r - m[0]).abs() + (g - m[1]).abs() + (b - m[2]).abs()) * 0.333;
                let edge_keep = (1.0 - diff * 5.0).clamp(0.15, 1.0);
                let mix = nr * 0.85 * edge_keep;
                r = r * (1.0 - mix) + m[0] * mix;
                g = g * (1.0 - mix) + m[1] * mix;
                b = b * (1.0 - mix) + m[2] * mix;
            }
            if tex.abs() > 0.005 || sharp > 0.005 {
                let hp_r = r - m[0];
                let hp_g = g - m[1];
                let hp_b = b - m[2];
                let boost = tex * 0.65 + sharp;
                r += hp_r * boost;
                g += hp_g * boost;
                b += hp_b * boost;
            }
        }

        if let Some(bw) = &blur_wide {
            let m = bw[idx];
            let lum_p = 0.2126 * r + 0.7152 * g + 0.0722 * b;
            let lum_b = 0.2126 * m[0] + 0.7152 * m[1] + 0.0722 * m[2];
            if clarity.abs() > 0.005 {
                let mid_mask = (4.0 * lum_p * (1.0 - lum_p)).clamp(0.0, 1.0);
                let d = (lum_p - lum_b) * clarity * 1.15 * mid_mask;
                r += d;
                g += d;
                b += d;
            }
            if ambiance.abs() > 0.005 {
                let d_amb = (0.5 - lum_b) * ambiance * 0.22 + (lum_p - lum_b) * ambiance * 0.45;
                r += d_amb;
                g += d_amb;
                b += d_amb;
            }
        }

        r *= exp_mult;
        g *= exp_mult;
        b *= exp_mult;
        r = ((r + bright) - 0.5) * contrast + 0.5;
        g = ((g + bright) - 0.5) * contrast + 0.5;
        b = ((b + bright) - 0.5) * contrast + 0.5;

        if dehaze.abs() > 0.005 {
            r = (r - 0.10 * dehaze) / (1.0 - 0.16 * dehaze).max(0.4);
            g = (g - 0.10 * dehaze) / (1.0 - 0.16 * dehaze).max(0.4);
            b = (b - 0.10 * dehaze) / (1.0 - 0.16 * dehaze).max(0.4);
        }

        let lum = (0.2126 * r + 0.7152 * g + 0.0722 * b).clamp(0.0, 1.2);
        if a.highlights.abs() > 0.5 && lum > 0.45 {
            let d = (a.highlights as f32 / 100.0) * ((lum - 0.45) / 0.55) * 0.42;
            r += d;
            g += d;
            b += d;
        }
        if a.shadows.abs() > 0.5 && lum < 0.55 {
            let d = (a.shadows as f32 / 100.0) * ((0.55 - lum) / 0.55) * 0.42;
            r += d;
            g += d;
            b += d;
        }
        if whites_adj.abs() > 0.002 && lum > 0.65 {
            let d = whites_adj * ((lum - 0.65) / 0.35);
            r += d;
            g += d;
            b += d;
        }
        if blacks_adj.abs() > 0.002 && lum < 0.35 {
            let d = blacks_adj * ((0.35 - lum) / 0.35);
            r += d;
            g += d;
            b += d;
        }

        if fade > 0.002 {
            r = fade + r * (1.0 - fade * 0.45);
            g = fade + g * (1.0 - fade * 0.45);
            b = fade + b * (1.0 - fade * 0.45);
        }

        if curve_active {
            r = eval_lut(&curve_lut, r);
            g = eval_lut(&curve_lut, g);
            b = eval_lut(&curve_lut, b);
        }

        r += warmth;
        b -= warmth;
        g += tint;

        let lum2 = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        let max_c = r.max(g).max(b);
        let min_c = r.min(g).min(b);
        let cur_sat = (max_c - min_c).clamp(0.0, 1.0);
        let dyn_sat = sat_base + vib * (1.0 - cur_sat) * 0.85 + ambiance * 0.18 + dehaze * 0.22;
        r = lum2 + (r - lum2) * dyn_sat;
        g = lum2 + (g - lum2) * dyn_sat;
        b = lum2 + (b - lum2) * dyn_sat;

        if hsl_active {
            let (nr_c, ng_c, nb_c) = apply_hsl_mixer(
                r.clamp(0.0, 1.0),
                g.clamp(0.0, 1.0),
                b.clamp(0.0, 1.0),
                a,
            );
            r = nr_c;
            g = ng_c;
            b = nb_c;
        }

        if sh_sat > 0.005 || hi_sat > 0.005 {
            let l_tone = (0.2126 * r + 0.7152 * g + 0.0722 * b).clamp(0.0, 1.0);
            if l_tone < split_bal && sh_sat > 0.005 {
                let sw = ((split_bal - l_tone) / split_bal.max(0.1)) * sh_sat;
                r = r * (1.0 - sw) + sh_rgb.0 * sw;
                g = g * (1.0 - sw) + sh_rgb.1 * sw;
                b = b * (1.0 - sw) + sh_rgb.2 * sw;
            } else if l_tone >= split_bal && hi_sat > 0.005 {
                let hw = ((l_tone - split_bal) / (1.0 - split_bal).max(0.1)) * hi_sat;
                r = r * (1.0 - hw) + hi_rgb.0 * hw;
                g = g * (1.0 - hw) + hi_rgb.1 * hw;
                b = b * (1.0 - hw) + hi_rgb.2 * hw;
            }
        }

        if !payload.selective_points.is_empty() {
            let fx_norm = (x as f32) / wf;
            let fy_norm = (y as f32) / hf;
            for (pt, ref_rgb) in payload.selective_points.iter().zip(sel_refs.iter()) {
                let dx = fx_norm - (pt.x as f32);
                let dy = fy_norm - (pt.y as f32);
                let rad = (pt.radius as f32).max(0.04);
                let dist = (dx * dx + dy * dy).sqrt();
                if dist < rad {
                    let dist_w = 1.0 - dist / rad;
                    let cdist = ((r - ref_rgb[0]).powi(2)
                        + (g - ref_rgb[1]).powi(2)
                        + (b - ref_rgb[2]).powi(2))
                    .sqrt();
                    let col_w = (1.0 - cdist * 1.4).clamp(0.2, 1.0);
                    let w_sel = dist_w * dist_w * col_w;
                    let sb = (pt.brightness as f32 / 100.0) * 0.45 * w_sel;
                    let sc = 1.0 + (pt.contrast as f32 / 100.0) * 0.7 * w_sel;
                    let ss = 1.0 + (pt.saturation as f32 / 100.0) * w_sel;
                    r = (r - 0.5) * sc + 0.5 + sb;
                    g = (g - 0.5) * sc + 0.5 + sb;
                    b = (b - 0.5) * sc + 0.5 + sb;
                    let ls = 0.2126 * r + 0.7152 * g + 0.0722 * b;
                    r = ls + (r - ls) * ss;
                    g = ls + (g - ls) * ss;
                    b = ls + (b - ls) * ss;
                }
            }
        }

        if vig.abs() > 0.005 {
            let nx = ((x as f32) / wf - 0.5) * 2.0;
            let ny = ((y as f32) / hf - 0.5) * 2.0;
            let dist = (nx * nx + ny * ny).sqrt();
            let over = ((dist - vig_mid) / (1.42 - vig_mid).max(0.1)).clamp(0.0, 1.0);
            let amt = over * over * vig;
            if vig > 0.0 {
                let fade_v = (1.0 - amt * 0.85).clamp(0.1, 1.0);
                r *= fade_v;
                g *= fade_v;
                b *= fade_v;
            } else {
                let lift = -amt * 0.45;
                r += lift;
                g += lift;
                b += lift;
            }
        }

        if grain > 0.002 {
            let lum_g = (0.2126 * r + 0.7152 * g + 0.0722 * b).clamp(0.0, 1.0);
            let g_amt = fast_hash_noise(x, y) * grain * (0.35 + 2.6 * lum_g * (1.0 - lum_g));
            r += g_amt;
            g += g_amt;
            b += g_amt;
        }

        px[0] = (r.clamp(0.0, 1.0) * 255.0).round() as u8;
        px[1] = (g.clamp(0.0, 1.0) * 255.0).round() as u8;
        px[2] = (b.clamp(0.0, 1.0) * 255.0).round() as u8;
    }

    let final_img = DynamicImage::ImageRgba8(rgba);
    let requested_ext = payload
        .format
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty());
    let ext = if payload.cutout {
        "png"
    } else if let Some(fmt) = requested_ext {
        fmt
    } else {
        own_writable_ext(src)
    };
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
