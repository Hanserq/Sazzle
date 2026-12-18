use futures_util::StreamExt;
use reqwest::Client;
use serde::{Deserialize, Serialize};
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::Command;
use tauri::{AppHandle, Emitter};

const RELEASES_API_URL: &str = "https://api.github.com/repos/Hanserq/Sazzle/releases/latest";
const RELEASES_PAGE_URL: &str = "https://github.com/Hanserq/Sazzle/releases/latest";

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct UpdateInfo {
    pub current_version: String,
    pub latest_version: String,
    pub update_available: bool,
    pub release_url: String,
    pub download_url: Option<String>,
    pub asset_name: Option<String>,
    pub notes: String,
}

#[derive(Debug, Deserialize)]
struct GitHubAsset {
    name: String,
    browser_download_url: String,
}

#[derive(Debug, Deserialize)]
struct GitHubRelease {
    tag_name: String,
    html_url: String,
    body: Option<String>,
    assets: Option<Vec<GitHubAsset>>,
}

pub fn normalize_tag(raw: &str) -> String {
    raw.trim()
        .trim_start_matches(['v', 'V'])
        .to_string()
}

pub fn is_newer_version(candidate: &str, current: &str) -> bool {
    let parse = |s: &str| -> Vec<u64> {
        let base = normalize_tag(s);
        let core = base.split('-').next().unwrap_or("");
        core.split('.')
            .map(|p| p.parse::<u64>().unwrap_or(0))
            .collect()
    };
    let a = parse(candidate);
    let b = parse(current);
    let n = a.len().max(b.len());
    for i in 0..n {
        let va = *a.get(i).unwrap_or(&0);
        let vb = *b.get(i).unwrap_or(&0);
        if va != vb {
            return va > vb;
        }
    }
    false
}

pub fn is_allowed_github_url(url_str: &str) -> bool {
    let Ok(parsed) = reqwest::Url::parse(url_str) else {
        return false;
    };
    if parsed.scheme() != "https" {
        return false;
    }
    let Some(host) = parsed.host_str().map(|h| h.to_lowercase()) else {
        return false;
    };
    host == "github.com"
        || host == "objects.githubusercontent.com"
        || host == "release-assets.githubusercontent.com"
        || host.ends_with(".githubusercontent.com")
}

pub fn select_preferred_asset(
    assets: &[(String, String)],
    os: &str,
    arch: &str,
    prefer_installer: bool,
) -> Option<(String, String)> {
    let arch_token = match arch {
        "aarch64" | "arm64" => "arm64",
        "x86" | "i686" => "x86",
        _ => "x64",
    };

    let candidates: Vec<String> = match os {
        "windows" => {
            if prefer_installer {
                vec![
                    format!("sazzle-windows-{arch_token}-setup.exe"),
                    format!("sazzle-windows-{arch_token}.msi"),
                    format!("sazzle-windows-{arch_token}-portable.zip"),
                ]
            } else {
                vec![
                    format!("sazzle-windows-{arch_token}-portable.zip"),
                    format!("sazzle-windows-{arch_token}-setup.exe"),
                ]
            }
        }
        "linux" => vec![
            format!("sazzle-linux-{arch_token}.appimage"),
            format!("sazzle-linux-{arch_token}.tar.gz"),
            format!("sazzle-linux-{arch_token}.deb"),
        ],
        _ => {
            if arch_token == "arm64" {
                vec!["sazzle-macos-arm64.zip".into(), "sazzle-macos-x64.zip".into()]
            } else {
                vec!["sazzle-macos-x64.zip".into(), "sazzle-macos-arm64.zip".into()]
            }
        }
    };

    for target in &candidates {
        if let Some((name, url)) = assets.iter().find(|(n, u)| {
            n.eq_ignore_ascii_case(target) && is_allowed_github_url(u)
        }) {
            return Some((name.clone(), url.clone()));
        }
    }
    None
}

fn current_app_target_path() -> PathBuf {
    #[cfg(target_os = "linux")]
    if let Ok(appimage) = std::env::var("APPIMAGE") {
        let p = PathBuf::from(appimage);
        if p.exists() {
            return p;
        }
    }
    let exe = std::env::current_exe().unwrap_or_default();
    #[cfg(target_os = "macos")]
    {
        for anc in exe.ancestors() {
            if anc.extension().and_then(|e| e.to_str()) == Some("app") {
                return anc.to_path_buf();
            }
        }
    }
    exe
}

fn is_windows_installed_setup() -> bool {
    if !cfg!(target_os = "windows") {
        return false;
    }
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            return dir.join("uninstall.exe").is_file();
        }
    }
    false
}

pub async fn check_for_updates() -> Result<UpdateInfo, String> {
    let current = env!("CARGO_PKG_VERSION").to_string();
    let client = Client::builder()
        .timeout(std::time::Duration::from_secs(12))
        .build()
        .map_err(|e| e.to_string())?;

    let resp = client
        .get(RELEASES_API_URL)
        .header("Accept", "application/vnd.github+json")
        .header("User-Agent", format!("Sazzle-Desktop/{current}"))
        .send()
        .await
        .map_err(|e| e.to_string())?;

    if resp.status().as_u16() == 404 {
        return Ok(UpdateInfo {
            current_version: current.clone(),
            latest_version: current,
            update_available: false,
            release_url: RELEASES_PAGE_URL.to_string(),
            download_url: None,
            asset_name: None,
            notes: String::new(),
        });
    }

    if !resp.status().is_success() {
        return Err(format!("GitHub API HTTP {}", resp.status()));
    }

    let rel: GitHubRelease = resp.json().await.map_err(|e| e.to_string())?;
    let latest = normalize_tag(&rel.tag_name);
    let update_available = is_newer_version(&latest, &current);
    let safe_release_url = if is_allowed_github_url(&rel.html_url) {
        rel.html_url
    } else {
        RELEASES_PAGE_URL.to_string()
    };

    let assets: Vec<(String, String)> = rel
        .assets
        .unwrap_or_default()
        .into_iter()
        .map(|a| (a.name, a.browser_download_url))
        .collect();

    let picked = select_preferred_asset(
        &assets,
        std::env::consts::OS,
        std::env::consts::ARCH,
        is_windows_installed_setup(),
    );

    Ok(UpdateInfo {
        current_version: current,
        latest_version: latest,
        update_available,
        release_url: safe_release_url,
        download_url: picked.as_ref().map(|p| p.1.clone()),
        asset_name: picked.map(|p| p.0),
        notes: rel.body.unwrap_or_default(),
    })
}

pub async fn install_update_and_relaunch(app: AppHandle) -> Result<(), String> {
    let info = check_for_updates().await?;
    if !info.update_available {
        return Err(format!("Already on latest v{}", info.current_version));
    }
    let Some(dl_url) = info.download_url else {
        return Err("No matching auto-update archive found; download manually from GitHub Releases.".to_string());
    };
    let asset_name = info.asset_name.unwrap_or_else(|| "sazzle-update".to_string());
    if !is_allowed_github_url(&dl_url) {
        return Err("Blocked non-GitHub update download URL".to_string());
    }

    let work_dir = std::env::temp_dir().join(format!("sazzle-upd-{}", uuid::Uuid::new_v4()));
    fs::create_dir_all(&work_dir).map_err(|e| e.to_string())?;
    let dl_path = work_dir.join(&asset_name);

    let client = Client::builder()
        .timeout(std::time::Duration::from_secs(180))
        .build()
        .map_err(|e| e.to_string())?;

    let resp = client
        .get(&dl_url)
        .header("User-Agent", format!("Sazzle-Desktop/{}", info.current_version))
        .send()
        .await
        .map_err(|e| e.to_string())?;
    if !resp.status().is_success() {
        let _ = fs::remove_dir_all(&work_dir);
        return Err(format!("Download HTTP {}", resp.status()));
    }

    let total = resp.content_length().unwrap_or(0);
    let mut downloaded: u64 = 0;
    let mut file = fs::File::create(&dl_path).map_err(|e| e.to_string())?;
    let mut stream = resp.bytes_stream();
    while let Some(chunk) = stream.next().await {
        let bytes = chunk.map_err(|e| e.to_string())?;
        file.write_all(&bytes).map_err(|e| e.to_string())?;
        downloaded += bytes.len() as u64;
        if total > 0 {
            let frac = (downloaded as f64 / total as f64).clamp(0.0, 1.0);
            let _ = app.emit("sazzle://update-progress", frac);
        }
    }
    file.flush().map_err(|e| e.to_string())?;
    drop(file);
    let _ = app.emit("sazzle://update-progress", 1.0f64);

    apply_downloaded_asset(&app, &dl_path, &work_dir, &asset_name)?;
    Ok(())
}

fn apply_downloaded_asset(
    app: &AppHandle,
    dl_path: &Path,
    work_dir: &Path,
    asset_name: &str,
) -> Result<(), String> {
    let lower = asset_name.to_lowercase();
    let pid = std::process::id();

    #[cfg(target_os = "macos")]
    {
        if lower.ends_with(".zip") {
            let target_app = current_app_target_path();
            if target_app.extension().and_then(|e| e.to_str()) != Some("app") {
                return Err("Move Sazzle.app into /Applications to install updates automatically.".to_string());
            }
            let extract_dir = work_dir.join("extracted");
            fs::create_dir_all(&extract_dir).map_err(|e| e.to_string())?;
            let status = Command::new("/usr/bin/ditto")
                .args(["-x", "-k"])
                .arg(dl_path)
                .arg(&extract_dir)
                .status()
                .map_err(|e| e.to_string())?;
            if !status.success() {
                return Err("Failed to unzip macOS update".to_string());
            }
            let mut found_app: Option<PathBuf> = None;
            for entry in walkdir::WalkDir::new(&extract_dir).max_depth(3).into_iter().flatten() {
                let p = entry.path();
                if p.is_dir() && p.extension().and_then(|e| e.to_str()) == Some("app") {
                    found_app = Some(p.to_path_buf());
                    break;
                }
            }
            let new_app = found_app.ok_or_else(|| "ZIP did not contain Sazzle.app".to_string())?;
            let script = work_dir.join("apply.sh");
            let body = r#"#!/bin/sh
OLD_PID="$1"
TARGET_APP="$2"
NEW_APP="$3"
WORK_DIR="$4"
BACKUP="${TARGET_APP}.backup-$$"
while kill -0 "$OLD_PID" 2>/dev/null; do sleep 0.1; done
/usr/bin/xattr -cr "$NEW_APP" 2>/dev/null || true
rm -rf "$BACKUP"
if mv "$TARGET_APP" "$BACKUP"; then
  if mv "$NEW_APP" "$TARGET_APP"; then
    rm -rf "$BACKUP" "$WORK_DIR"
    /usr/bin/open "$TARGET_APP"
    exit 0
  else
    mv "$BACKUP" "$TARGET_APP" 2>/dev/null || true
  fi
fi
rm -rf "$WORK_DIR"
exit 1
"#;
            fs::write(&script, body).map_err(|e| e.to_string())?;
            Command::new("/bin/sh")
                .arg(&script)
                .arg(pid.to_string())
                .arg(&target_app)
                .arg(&new_app)
                .arg(work_dir)
                .spawn()
                .map_err(|e| e.to_string())?;

            let app_exit = app.clone();
            std::thread::spawn(move || {
                std::thread::sleep(std::time::Duration::from_millis(120));
                app_exit.exit(0);
            });
            return Ok(());
        }
    }

    #[cfg(target_os = "windows")]
    {
        let current_exe = std::env::current_exe().map_err(|e| e.to_string())?;
        if lower.ends_with(".exe") {
            let ps = work_dir.join("apply.ps1");
            let script = format!(
                "Wait-Process -Id {pid} -ErrorAction SilentlyContinue\nStart-Process -FilePath '{}' -ArgumentList '/S' -Wait\nStart-Process -FilePath '{}'\nRemove-Item -Recurse -Force '{}' -ErrorAction SilentlyContinue\n",
                dl_path.display().to_string().replace('\'', "''"),
                current_exe.display().to_string().replace('\'', "''"),
                work_dir.display().to_string().replace('\'', "''")
            );
            fs::write(&ps, script).map_err(|e| e.to_string())?;
            Command::new("powershell")
                .args(["-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File"])
                .arg(&ps)
                .spawn()
                .map_err(|e| e.to_string())?;
            let app_exit = app.clone();
            std::thread::spawn(move || {
                std::thread::sleep(std::time::Duration::from_millis(120));
                app_exit.exit(0);
            });
            return Ok(());
        }
        if lower.ends_with(".zip") {
            let extract_dir = work_dir.join("extracted");
            fs::create_dir_all(&extract_dir).map_err(|e| e.to_string())?;
            let file = fs::File::open(dl_path).map_err(|e| e.to_string())?;
            let mut ar = zip::ZipArchive::new(file).map_err(|e| e.to_string())?;
            let mut new_exe: Option<PathBuf> = None;
            for i in 0..ar.len() {
                let mut entry = ar.by_index(i).map_err(|e| e.to_string())?;
                let Some(rel) = entry.enclosed_name().map(|p| p.to_owned()) else { continue };
                let dest = extract_dir.join(&rel);
                if entry.is_dir() {
                    let _ = fs::create_dir_all(&dest);
                } else {
                    if let Some(p) = dest.parent() { let _ = fs::create_dir_all(p); }
                    let mut out = fs::File::create(&dest).map_err(|e| e.to_string())?;
                    std::io::copy(&mut entry, &mut out).map_err(|e| e.to_string())?;
                    if dest.extension().and_then(|e| e.to_str()).map(|s| s.eq_ignore_ascii_case("exe")).unwrap_or(false) {
                        new_exe = Some(dest);
                    }
                }
            }
            let src_exe = new_exe.ok_or_else(|| "Portable ZIP missing executable".to_string())?;
            let ps = work_dir.join("apply.ps1");
            let script = format!(
                "Wait-Process -Id {pid} -ErrorAction SilentlyContinue\nCopy-Item -Force '{}' '{}'\nStart-Process -FilePath '{}'\nRemove-Item -Recurse -Force '{}' -ErrorAction SilentlyContinue\n",
                src_exe.display().to_string().replace('\'', "''"),
                current_exe.display().to_string().replace('\'', "''"),
                current_exe.display().to_string().replace('\'', "''"),
                work_dir.display().to_string().replace('\'', "''")
            );
            fs::write(&ps, script).map_err(|e| e.to_string())?;
            Command::new("powershell")
                .args(["-NoProfile", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File"])
                .arg(&ps)
                .spawn()
                .map_err(|e| e.to_string())?;
            let app_exit = app.clone();
            std::thread::spawn(move || {
                std::thread::sleep(std::time::Duration::from_millis(120));
                app_exit.exit(0);
            });
            return Ok(());
        }
    }

    #[cfg(target_os = "linux")]
    {
        if lower.ends_with(".appimage") {
            let target = current_app_target_path();
            let _ = Command::new("chmod").arg("+x").arg(dl_path).status();
            let script = work_dir.join("apply.sh");
            let body = r#"#!/bin/sh
OLD_PID="$1"
TARGET="$2"
NEW_BIN="$3"
WORK_DIR="$4"
while kill -0 "$OLD_PID" 2>/dev/null; do sleep 0.1; done
mv -f "$NEW_BIN" "$TARGET"
chmod +x "$TARGET"
nohup "$TARGET" >/dev/null 2>&1 &
rm -rf "$WORK_DIR"
"#;
            fs::write(&script, body).map_err(|e| e.to_string())?;
            Command::new("/bin/sh")
                .arg(&script)
                .arg(pid.to_string())
                .arg(&target)
                .arg(dl_path)
                .arg(work_dir)
                .spawn()
                .map_err(|e| e.to_string())?;
            let app_exit = app.clone();
            std::thread::spawn(move || {
                std::thread::sleep(std::time::Duration::from_millis(120));
                app_exit.exit(0);
            });
            return Ok(());
        }
    }

    let _ = fs::remove_dir_all(work_dir);
    Err(format!("Downloaded {} — install manually from Downloads or GitHub Releases", dl_path.display()))
}

pub fn app_bundle_location() -> Option<PathBuf> {
    let p = current_app_target_path();
    if p.exists() { Some(p) } else { None }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn semver_and_asset_selection_work_across_oses() {
        assert_eq!(normalize_tag("v1.0.2"), "1.0.2");
        assert!(is_newer_version("v1.0.2", "1.0.1"));
        assert!(!is_newer_version("1.0.1", "1.0.1"));
        assert!(is_allowed_github_url("https://github.com/Hanserq/Sazzle/releases/download/v1.0.2/Sazzle-windows-x64-setup.exe"));
        assert!(!is_allowed_github_url("http://insecure.example.com/a.zip"));

        let assets = vec![
            ("Sazzle-windows-x64-setup.exe".into(), "https://github.com/Hanserq/Sazzle/releases/download/v1.0.2/setup.exe".into()),
            ("Sazzle-windows-x64-portable.zip".into(), "https://github.com/Hanserq/Sazzle/releases/download/v1.0.2/win.zip".into()),
            ("Sazzle-linux-arm64.AppImage".into(), "https://github.com/Hanserq/Sazzle/releases/download/v1.0.2/linux.AppImage".into()),
            ("Sazzle-macos-x64.zip".into(), "https://github.com/Hanserq/Sazzle/releases/download/v1.0.2/mac.zip".into()),
        ];

        assert_eq!(
            select_preferred_asset(&assets, "windows", "x86_64", true).unwrap().0,
            "Sazzle-windows-x64-setup.exe"
        );
        assert_eq!(
            select_preferred_asset(&assets, "windows", "x86_64", false).unwrap().0,
            "Sazzle-windows-x64-portable.zip"
        );
        assert_eq!(
            select_preferred_asset(&assets, "linux", "aarch64", false).unwrap().0,
            "Sazzle-linux-arm64.AppImage"
        );
        assert_eq!(
            select_preferred_asset(&assets, "macos", "x86_64", false).unwrap().0,
            "Sazzle-macos-x64.zip"
        );
    }
}
