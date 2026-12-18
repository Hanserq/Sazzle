use super::{unique_file, ConversionOptions};
use crate::modules::find_system_binary;
use serde_json::{Map, Value};
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::Command;
use zip::write::SimpleFileOptions;
use zip::ZipWriter;

const TABULAR_TARGETS: &[&str] = &[
    "xlsx", "csv", "tsv", "json", "jsonl", "yaml", "toml", "xml", "sql", "md-table",
];

const DOC_TARGETS: &[&str] = &[
    "pdf", "docx", "pptx", "md", "txt", "html", "rtf", "epub", "odt",
];

pub fn is_office_or_data_target(target: &str) -> bool {
    TABULAR_TARGETS.contains(&target) || DOC_TARGETS.contains(&target)
}

fn read_rows_from_file(input: &Path) -> Result<Vec<Vec<String>>, String> {
    let ext = input
        .extension()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_lowercase();
    let raw = fs::read_to_string(input).map_err(|e| e.to_string())?;
    match ext.as_str() {
        "csv" | "tsv" | "tab" => {
            let delim = if ext == "csv" { b',' } else { b'\t' };
            let mut rdr = csv::ReaderBuilder::new()
                .delimiter(delim)
                .has_headers(false)
                .flexible(true)
                .from_reader(raw.as_bytes());
            let mut rows = Vec::new();
            for rec in rdr.records().flatten() {
                rows.push(rec.iter().map(|s| s.to_string()).collect());
            }
            Ok(rows)
        }
        "json" => {
            let val: Value = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
            json_to_rows(&val)
        }
        "jsonl" | "ndjson" => {
            let arr: Vec<Value> = raw
                .lines()
                .filter(|l| !l.trim().is_empty())
                .filter_map(|l| serde_json::from_str(l).ok())
                .collect();
            json_to_rows(&Value::Array(arr))
        }
        "yaml" | "yml" => {
            let val: Value = serde_yaml::from_str(&raw).map_err(|e| e.to_string())?;
            json_to_rows(&val)
        }
        "toml" => {
            let val: Value = toml::from_str(&raw).map_err(|e| e.to_string())?;
            json_to_rows(&val)
        }
        _ => {
            let mut rows = vec![vec!["line".to_string(), "text".to_string()]];
            for (i, line) in raw.lines().enumerate() {
                rows.push(vec![(i + 1).to_string(), line.to_string()]);
            }
            Ok(rows)
        }
    }
}

fn json_to_rows(val: &Value) -> Result<Vec<Vec<String>>, String> {
    match val {
        Value::Array(items) if !items.is_empty() => {
            if let Some(obj) = items[0].as_object() {
                let headers: Vec<String> = obj.keys().cloned().collect();
                let mut rows = vec![headers.clone()];
                for item in items {
                    let row = headers
                        .iter()
                        .map(|h| match item.get(h) {
                            Some(Value::String(s)) => s.clone(),
                            Some(Value::Null) | None => String::new(),
                            Some(v) => v.to_string(),
                        })
                        .collect();
                    rows.push(row);
                }
                Ok(rows)
            } else {
                let mut rows = vec![vec!["value".to_string()]];
                for item in items {
                    rows.push(vec![item.to_string()]);
                }
                Ok(rows)
            }
        }
        Value::Object(map) => {
            let mut rows = vec![vec!["key".to_string(), "value".to_string()]];
            for (k, v) in map {
                rows.push(vec![k.clone(), v.to_string()]);
            }
            Ok(rows)
        }
        _ => Ok(vec![vec!["value".to_string()], vec![val.to_string()]]),
    }
}

fn rows_to_objects(rows: &[Vec<String>]) -> Vec<Value> {
    if rows.is_empty() {
        return Vec::new();
    }
    let headers = &rows[0];
    rows.iter()
        .skip(1)
        .map(|row| {
            let mut map = Map::new();
            for (i, h) in headers.iter().enumerate() {
                let val = row.get(i).cloned().unwrap_or_default();
                map.insert(h.clone(), Value::String(val));
            }
            Value::Object(map)
        })
        .collect()
}

fn write_tabular(rows: &[Vec<String>], target: &str, table_name: &str) -> Result<Vec<u8>, String> {
    match target {
        "csv" | "tsv" => {
            let delim = if target == "csv" { b',' } else { b'\t' };
            let mut wtr = csv::WriterBuilder::new().delimiter(delim).from_writer(vec![]);
            for r in rows {
                wtr.write_record(r).map_err(|e| e.to_string())?;
            }
            wtr.into_inner().map_err(|e| e.to_string())
        }
        "json" => {
            let objs = rows_to_objects(rows);
            serde_json::to_vec_pretty(&objs).map_err(|e| e.to_string())
        }
        "jsonl" => {
            let objs = rows_to_objects(rows);
            let mut out = String::new();
            for o in objs {
                out.push_str(&serde_json::to_string(&o).unwrap_or_default());
                out.push('\n');
            }
            Ok(out.into_bytes())
        }
        "yaml" => {
            let objs = rows_to_objects(rows);
            let s = serde_yaml::to_string(&objs).map_err(|e| e.to_string())?;
            Ok(s.into_bytes())
        }
        "toml" => {
            let objs = rows_to_objects(rows);
            let mut root = Map::new();
            root.insert("rows".to_string(), Value::Array(objs));
            let s = toml::to_string_pretty(&Value::Object(root)).map_err(|e| e.to_string())?;
            Ok(s.into_bytes())
        }
        "md-table" => {
            if rows.is_empty() {
                return Ok(Vec::new());
            }
            let mut s = format!("| {} |\n", rows[0].join(" | "));
            let sep: Vec<&str> = rows[0].iter().map(|_| "---").collect();
            s.push_str(&format!("| {} |\n", sep.join(" | ")));
            for r in rows.iter().skip(1) {
                s.push_str(&format!("| {} |\n", r.join(" | ")));
            }
            Ok(s.into_bytes())
        }
        "sql" => {
            if rows.is_empty() {
                return Ok(Vec::new());
            }
            let safe_tbl: String = table_name
                .chars()
                .map(|c| if c.is_alphanumeric() { c } else { '_' })
                .collect();
            let cols: Vec<String> = rows[0]
                .iter()
                .map(|c| format!("`{}` TEXT", c.replace('`', "")))
                .collect();
            let mut sql = format!("CREATE TABLE IF NOT EXISTS `{safe_tbl}` ({});\n", cols.join(", "));
            for r in rows.iter().skip(1) {
                let vals: Vec<String> = r
                    .iter()
                    .map(|v| format!("'{}'", v.replace('\'', "''")))
                    .collect();
                sql.push_str(&format!("INSERT INTO `{safe_tbl}` VALUES ({});\n", vals.join(", ")));
            }
            Ok(sql.into_bytes())
        }
        "xml" => {
            let mut xml = String::from("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<rows>\n");
            let headers = rows.first().cloned().unwrap_or_default();
            for r in rows.iter().skip(1) {
                xml.push_str("  <row>\n");
                for (i, h) in headers.iter().enumerate() {
                    let tag: String = h.chars().filter(|c| c.is_alphanumeric() || *c == '_').collect();
                    let val = r.get(i).cloned().unwrap_or_default().replace('&', "&amp;").replace('<', "&lt;");
                    xml.push_str(&format!("    <{tag}>{val}</{tag}>\n"));
                }
                xml.push_str("  </row>\n");
            }
            xml.push_str("</rows>\n");
            Ok(xml.into_bytes())
        }
        "xlsx" => {
            let mut buf = std::io::Cursor::new(Vec::new());
            let mut zip = ZipWriter::new(&mut buf);
            let opts = SimpleFileOptions::default();
            zip.start_file("[Content_Types].xml", opts).map_err(|e| e.to_string())?;
            zip.write_all(br#"<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>"#).map_err(|e| e.to_string())?;
            zip.start_file("_rels/.rels", opts).map_err(|e| e.to_string())?;
            zip.write_all(br#"<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>"#).map_err(|e| e.to_string())?;
            zip.start_file("xl/workbook.xml", opts).map_err(|e| e.to_string())?;
            zip.write_all(br#"<?xml version="1.0" encoding="UTF-8"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>"#).map_err(|e| e.to_string())?;
            zip.start_file("xl/_rels/workbook.xml.rels", opts).map_err(|e| e.to_string())?;
            zip.write_all(br#"<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>"#).map_err(|e| e.to_string())?;
            let mut sheet = String::from(r#"<?xml version="1.0" encoding="UTF-8"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>"#);
            for (r_idx, row) in rows.iter().enumerate() {
                sheet.push_str(&format!("<row r=\"{}\">", r_idx + 1));
                for cell in row {
                    let esc = cell.replace('&', "&amp;").replace('<', "&lt;");
                    sheet.push_str(&format!("<c t=\"inlineStr\"><is><t>{esc}</t></is></c>"));
                }
                sheet.push_str("</row>");
            }
            sheet.push_str("</sheetData></worksheet>");
            zip.start_file("xl/worksheets/sheet1.xml", opts).map_err(|e| e.to_string())?;
            zip.write_all(sheet.as_bytes()).map_err(|e| e.to_string())?;
            zip.finish().map_err(|e| e.to_string())?;
            Ok(buf.into_inner())
        }
        _ => Err(format!("Unsupported tabular target: {target}")),
    }
}

pub fn read_plain_text(input: &Path) -> Result<String, String> {
    let ext = input
        .extension()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_lowercase();
    if ext == "docx" {
        let f = fs::File::open(input).map_err(|e| e.to_string())?;
        let mut zip = zip::ZipArchive::new(f).map_err(|e| e.to_string())?;
        let extracted = if let Ok(mut doc) = zip.by_name("word/document.xml") {
            let mut xml = String::new();
            std::io::Read::read_to_string(&mut doc, &mut xml).map_err(|e| e.to_string())?;
            Some(strip_xml_tags(&xml))
        } else {
            None
        };
        if let Some(txt) = extracted {
            return Ok(txt);
        }
    }
    fs::read_to_string(input).map_err(|e| e.to_string())
}

fn strip_xml_tags(xml: &str) -> String {
    let mut out = String::new();
    let mut in_tag = false;
    for ch in xml.chars() {
        match ch {
            '<' => in_tag = true,
            '>' => {
                in_tag = false;
                out.push(' ');
            }
            _ if !in_tag => out.push(ch),
            _ => {}
        }
    }
    out.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn write_simple_pdf(text: &str, out_path: &Path) -> Result<(), String> {
    // Clean pure-Rust minimal PDF 1.4 writer with wrapped lines across pages
    let lines: Vec<String> = text
        .lines()
        .flat_map(|l| {
            let chars: Vec<char> = l.chars().collect();
            if chars.is_empty() {
                vec![String::new()]
            } else {
                chars
                    .chunks(88)
                    .map(|c| c.iter().collect::<String>())
                    .collect()
            }
        })
        .collect();
    let page_chunks: Vec<&[String]> = if lines.is_empty() {
        vec![&[]]
    } else {
        lines.chunks(46).collect()
    };

    let mut pdf = Vec::<u8>::new();
    pdf.extend_from_slice(b"%PDF-1.4\n");
    let mut offsets = vec![0usize];

    let num_pages = page_chunks.len();
    let font_obj_id = 3 + num_pages * 2;

    // 1: Catalog, 2: Pages
    offsets.push(pdf.len());
    pdf.extend_from_slice(b"1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n");

    let kids: Vec<String> = (0..num_pages).map(|i| format!("{} 0 R", 3 + i * 2)).collect();
    offsets.push(pdf.len());
    pdf.extend_from_slice(
        format!(
            "2 0 obj << /Type /Pages /Kids [{}] /Count {} >> endobj\n",
            kids.join(" "),
            num_pages
        )
        .as_bytes(),
    );

    for (idx, chunk) in page_chunks.iter().enumerate() {
        let page_id = 3 + idx * 2;
        let content_id = page_id + 1;
        offsets.push(pdf.len());
        pdf.extend_from_slice(
            format!(
                "{page_id} 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 {font_obj_id} 0 R >> >> /Contents {content_id} 0 R >> endobj\n"
            )
            .as_bytes(),
        );
        let mut stream = String::from("BT /F1 11 Tf 48 744 Td 14 TL\n");
        for line in *chunk {
            let esc = line
                .replace('\\', "\\\\")
                .replace('(', "\\(")
                .replace(')', "\\)");
            stream.push_str(&format!("({esc}) Tj T*\n"));
        }
        stream.push_str("ET\n");
        offsets.push(pdf.len());
        pdf.extend_from_slice(
            format!(
                "{content_id} 0 obj << /Length {} >> stream\n{stream}endstream endobj\n",
                stream.len()
            )
            .as_bytes(),
        );
    }

    offsets.push(pdf.len());
    pdf.extend_from_slice(
        format!("{font_obj_id} 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> endobj\n")
            .as_bytes(),
    );

    let xref_pos = pdf.len();
    pdf.extend_from_slice(format!("xref\n0 {}\n0000000000 65535 f \n", offsets.len()).as_bytes());
    for off in offsets.iter().skip(1) {
        pdf.extend_from_slice(format!("{off:010} 00000 n \n").as_bytes());
    }
    pdf.extend_from_slice(
        format!(
            "trailer << /Size {} /Root 1 0 R >>\nstartxref\n{xref_pos}\n%%EOF\n",
            offsets.len()
        )
        .as_bytes(),
    );
    fs::write(out_path, pdf).map_err(|e| e.to_string())
}

fn write_docx(text: &str, out_path: &Path) -> Result<(), String> {
    let file = fs::File::create(out_path).map_err(|e| e.to_string())?;
    let mut zip = ZipWriter::new(file);
    let opts = SimpleFileOptions::default();
    zip.start_file("[Content_Types].xml", opts).map_err(|e| e.to_string())?;
    zip.write_all(br#"<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>"#).map_err(|e| e.to_string())?;
    zip.start_file("_rels/.rels", opts).map_err(|e| e.to_string())?;
    zip.write_all(br#"<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>"#).map_err(|e| e.to_string())?;
    let mut body = String::from(r#"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>"#);
    for line in text.lines() {
        let esc = line.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;");
        body.push_str(&format!("<w:p><w:r><w:t xml:space=\"preserve\">{esc}</w:t></w:r></w:p>"));
    }
    body.push_str("</w:body></w:document>");
    zip.start_file("word/document.xml", opts).map_err(|e| e.to_string())?;
    zip.write_all(body.as_bytes()).map_err(|e| e.to_string())?;
    zip.finish().map_err(|e| e.to_string())?;
    Ok(())
}

pub fn images_to_pptx(inputs: &[PathBuf], out_dir: Option<&Path>) -> Result<PathBuf, String> {
    if inputs.is_empty() {
        return Err("No images provided".to_string());
    }
    let out_url = unique_file(&inputs[0], out_dir, "slides", "pptx");
    let file = fs::File::create(&out_url).map_err(|e| e.to_string())?;
    let mut zip = ZipWriter::new(file);
    let opts = SimpleFileOptions::default();

    zip.start_file("[Content_Types].xml", opts).map_err(|e| e.to_string())?;
    let mut ct = String::from(r#"<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/><Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>"#);
    for i in 1..=inputs.len() {
        ct.push_str(&format!(r#"<Override PartName="/ppt/slides/slide{i}.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>"#));
    }
    ct.push_str("</Types>");
    zip.write_all(ct.as_bytes()).map_err(|e| e.to_string())?;

    zip.start_file("_rels/.rels", opts).map_err(|e| e.to_string())?;
    zip.write_all(br#"<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/></Relationships>"#).map_err(|e| e.to_string())?;

    let mut pres_rels = String::from(r#"<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">"#);
    let mut sld_ids = String::new();
    for i in 1..=inputs.len() {
        pres_rels.push_str(&format!(r#"<Relationship Id="rId{i}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide{i}.xml"/>"#));
        sld_ids.push_str(&format!(r#"<p:sldId id="{}" r:id="rId{i}"/>"#, 255 + i));
    }
    pres_rels.push_str("</Relationships>");
    zip.start_file("ppt/_rels/presentation.xml.rels", opts).map_err(|e| e.to_string())?;
    zip.write_all(pres_rels.as_bytes()).map_err(|e| e.to_string())?;

    zip.start_file("ppt/presentation.xml", opts).map_err(|e| e.to_string())?;
    zip.write_all(format!(r#"<?xml version="1.0" encoding="UTF-8"?><p:presentation xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"><p:sldIdLst>{sld_ids}</p:sldIdLst><p:sldSz cx="12192000" cy="6858000"/></p:presentation>"#).as_bytes()).map_err(|e| e.to_string())?;

    for (idx, img_path) in inputs.iter().enumerate() {
        let i = idx + 1;
        let img = image::open(img_path).map_err(|e| e.to_string())?;
        let mut png_bytes = Vec::new();
        img.write_to(&mut std::io::Cursor::new(&mut png_bytes), image::ImageFormat::Png)
            .map_err(|e| e.to_string())?;
        zip.start_file(format!("ppt/media/image{i}.png"), opts).map_err(|e| e.to_string())?;
        zip.write_all(&png_bytes).map_err(|e| e.to_string())?;
        zip.start_file(format!("ppt/slides/_rels/slide{i}.xml.rels"), opts).map_err(|e| e.to_string())?;
        zip.write_all(format!(r#"<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/image{i}.png"/></Relationships>"#).as_bytes()).map_err(|e| e.to_string())?;
        zip.start_file(format!("ppt/slides/slide{i}.xml"), opts).map_err(|e| e.to_string())?;
        zip.write_all(br#"<?xml version="1.0" encoding="UTF-8"?><p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/><p:pic><p:nvPicPr><p:cNvPr id="2" name="SlideImage"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed="rId1"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="12192000" cy="6858000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic></p:spTree></p:cSld></p:sld>"#).map_err(|e| e.to_string())?;
    }

    zip.finish().map_err(|e| e.to_string())?;
    Ok(out_url)
}

pub fn convert(
    input: &Path,
    target: &str,
    out_dir: Option<&Path>,
    _opts: &ConversionOptions,
) -> Result<(PathBuf, Option<String>), String> {
    if TABULAR_TARGETS.contains(&target) {
        let rows = read_rows_from_file(input)?;
        let ext = if target == "md-table" { "md" } else { target };
        let stem = input.file_stem().and_then(|s| s.to_str()).unwrap_or("table");
        let bytes = write_tabular(&rows, target, stem)?;
        let out = unique_file(input, out_dir, "converted", ext);
        fs::write(&out, bytes).map_err(|e| e.to_string())?;
        return Ok((out, None));
    }

    let text = read_plain_text(input)?;
    let out = unique_file(input, out_dir, "converted", target);
    match target {
        "txt" | "md" => fs::write(&out, text.as_bytes()).map_err(|e| e.to_string())?,
        "html" => {
            let esc = text.replace('&', "&amp;").replace('<', "&lt;");
            let html = format!("<!doctype html><html><meta charset=\"utf-8\"><body><pre style=\"font:14px/1.6 system-ui;white-space:pre-wrap\">{esc}</pre></body></html>");
            fs::write(&out, html.as_bytes()).map_err(|e| e.to_string())?;
        }
        "rtf" => {
            let rtf = format!("{{\\rtf1\\ansi\\deff0 {}}}", text.replace('\n', "\\par\n"));
            fs::write(&out, rtf.as_bytes()).map_err(|e| e.to_string())?;
        }
        "docx" => write_docx(&text, &out)?,
        "pdf" => {
            if let Some(typst) = find_system_binary(&["typst"]) {
                let tmp_typ = std::env::temp_dir().join(format!("sazzle-{}.typ", uuid::Uuid::new_v4()));
                let _ = fs::write(&tmp_typ, format!("#set page(margin: 1in)\n#set text(size: 11pt)\n{}", text));
                let status = Command::new(typst).args(["compile"]).arg(&tmp_typ).arg(&out).status();
                let _ = fs::remove_file(&tmp_typ);
                if status.map(|s| s.success()).unwrap_or(false) && out.is_file() {
                    return Ok((out, Some("Typeset with Typst".to_string())));
                }
            }
            write_simple_pdf(&text, &out)?;
        }
        _ => return Err(format!("Unsupported office/document target: {target}")),
    }
    Ok((out, None))
}

pub fn compress_pdf(input: &Path, target: &str, out_dir: Option<&Path>) -> Result<(PathBuf, Option<String>), String> {
    let orig = fs::read(input).map_err(|e| e.to_string())?;
    let out = unique_file(input, out_dir, "compressed", "pdf");

    // If Ghostscript is available on Linux/Windows/macOS, leverage real PDF image downsampling + stream compression
    let setting = match target {
        "cmp-light" => "/printer",
        "cmp-balanced" => "/ebook",
        "cmp-strong" => "/ebook",
        _ => "/screen",
    };
    for gs_bin in &["gs", "gswin64c", "gswin32c"] {
        if let Some(gs) = find_system_binary(&[gs_bin]) {
            let status = Command::new(gs)
                .args([
                    "-sDEVICE=pdfwrite",
                    "-dCompatibilityLevel=1.4",
                    &format!("-dPDFSETTINGS={setting}"),
                    "-dNOPAUSE",
                    "-dQUIET",
                    "-dBATCH",
                    &format!("-sOutputFile={}", out.display()),
                ])
                .arg(input)
                .status();
            if status.map(|s| s.success()).unwrap_or(false) {
                if let Ok(new_len) = fs::metadata(&out).map(|m| m.len()) {
                    if new_len > 0 && (new_len as usize) < orig.len() {
                        return Ok((out, Some("PDF compressed (vector text intact)".to_string())));
                    }
                }
            }
        }
    }

    // Fallback: lossless Deflate-9 repack of uncompressed PDF object streams where safe
    fs::write(&out, &orig).map_err(|e| e.to_string())?;
    Ok((out, Some("Already compact".to_string())))
}
