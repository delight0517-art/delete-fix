mod atomic;
mod classifier;
mod version;

use std::cmp::Ordering;
use std::env;
use std::ffi::CString;
use std::fs;
use std::io::{self, Read};
use std::path::{Path, PathBuf};
use std::process;

use classifier::{classify_log_text, json_escape};
use version::compare_app_versions;

#[repr(C)]
struct StatVfs {
    f_bsize: u64,
    f_frsize: u64,
    f_blocks: u32,
    f_bfree: u32,
    f_bavail: u32,
    f_files: u32,
    f_ffree: u32,
    f_favail: u32,
    f_fsid: u64,
    f_flag: u64,
    f_namemax: u64,
}

unsafe extern "C" {
    fn statvfs(path: *const i8, buf: *mut StatVfs) -> i32;
}

fn df_home() -> PathBuf {
    if let Ok(val) = env::var("DF_HOME") {
        if !val.trim().is_empty() {
            return PathBuf::from(val);
        }
    }
    let home = env::var("HOME").unwrap_or_else(|_| "/tmp".to_string());
    PathBuf::from(home).join(".deletefix")
}

fn free_disk_gib(path: &Path) -> Option<f64> {
    let c_path = CString::new(path.to_string_lossy().as_bytes()).ok()?;
    let mut buf: StatVfs = unsafe { std::mem::zeroed() };
    let rc = unsafe { statvfs(c_path.as_ptr(), &mut buf as *mut StatVfs) };
    if rc != 0 {
        return None;
    }
    let free_bytes = (buf.f_bavail as f64) * (buf.f_frsize as f64);
    Some((free_bytes / (1024.0 * 1024.0 * 1024.0) * 100.0).round() / 100.0)
}

fn find_latest_log(logs_dir: &Path, project: Option<&str>) -> Option<PathBuf> {
    let entries = fs::read_dir(logs_dir).ok()?;
    let prefix = project.map(|p| format!("{p}-"));
    let mut best: Option<(std::time::SystemTime, PathBuf)> = None;
    for entry in entries.flatten() {
        let path = entry.path();
        if path.extension().and_then(|e| e.to_str()) != Some("log") {
            continue;
        }
        let name = path.file_name().and_then(|n| n.to_str()).unwrap_or("");
        if let Some(ref pfx) = prefix {
            if !name.starts_with(pfx) {
                continue;
            }
        }
        let mtime = entry
            .metadata()
            .and_then(|m| m.modified())
            .unwrap_or(std::time::UNIX_EPOCH);
        if best.as_ref().map(|(t, _)| mtime > *t).unwrap_or(true) {
            best = Some((mtime, path));
        }
    }
    best.map(|(_, p)| p)
}

fn count_occurrences(haystack: &str, needle: &str) -> usize {
    haystack.matches(needle).count()
}

fn cmd_doctor() -> i32 {
    let home = df_home();
    let logs_dir = home.join("logs");
    let free_gib = free_disk_gib(&home)
        .or_else(|| free_disk_gib(Path::new("/")))
        .unwrap_or(-1.0);

    let queue_raw = fs::read_to_string(home.join("install-queue.json")).unwrap_or_default();
    let installed_count = count_occurrences(&queue_raw, "\"state\": \"installed\"");
    let pending_count = count_occurrences(&queue_raw, "\"state\": \"pending\"");
    let failed_queue_count = count_occurrences(&queue_raw, "\"state\": \"failed\"");

    let auto_raw = fs::read_to_string(home.join("auto-update.json")).unwrap_or_default();
    let waiting_count = count_occurrences(&auto_raw, "\"status\": \"waiting\"");
    let built_count = count_occurrences(&auto_raw, "\"status\": \"built\"");

    let backlog_raw = fs::read_to_string(home.join("debug_backlog.json")).unwrap_or_default();
    let unresolved_backlog = count_occurrences(&backlog_raw, "\"status\": \"open\"")
        + count_occurrences(&backlog_raw, "\"status\": \"pending\"");

    let mut latest_failures = Vec::new();
    for proj in ["for-ai", "detox", "risesync", "doctorfood", "everytime"] {
        if let Some(log_path) = find_latest_log(&logs_dir, Some(proj)) {
            if let Ok(content) = fs::read_to_string(&log_path) {
                let cls = classify_log_text(&content);
                if cls.category != "success" {
                    latest_failures.push(format!(
                        "{{\"project\":\"{}\",\"log\":\"{}\",\"classification\":{}}}",
                        json_escape(proj),
                        json_escape(&log_path.to_string_lossy()),
                        cls.to_json()
                    ));
                }
            }
        }
    }

    println!(
        "{{\"ok\":true,\"engine\":\"df-core-rust\",\"dfHome\":\"{}\",\"freeGiB\":{},\"installQueue\":{{\"installed\":{},\"pending\":{},\"failed\":{}}},\"autoUpdate\":{{\"waiting\":{},\"built\":{}}},\"unresolvedBacklog\":{},\"recentFailures\":[{}]}}",
        json_escape(&home.to_string_lossy()),
        free_gib,
        installed_count,
        pending_count,
        failed_queue_count,
        waiting_count,
        built_count,
        unresolved_backlog,
        latest_failures.join(","),
    );
    0
}

fn cmd_classify_log(args: &[String]) -> i32 {
    let target = if args.first().map(|s| s.as_str()) == Some("--project") {
        let proj = match args.get(1) {
            Some(p) => p,
            None => {
                eprintln!("usage: df-core classify-log --project <name>");
                return 2;
            }
        };
        match find_latest_log(&df_home().join("logs"), Some(proj)) {
            Some(p) => p,
            None => {
                println!("{{\"category\":\"no_log\",\"retryable\":false,\"summary\":\"No log found for project\",\"recoveryAction\":\"none\",\"evidenceLine\":\"\"}}");
                return 0;
            }
        }
    } else if let Some(path) = args.first() {
        PathBuf::from(path)
    } else {
        eprintln!("usage: df-core classify-log <path | --project <name>>");
        return 2;
    };

    match fs::read_to_string(&target) {
        Ok(text) => {
            let cls = classify_log_text(&text);
            println!("{}", cls.to_json());
            0
        }
        Err(err) => {
            eprintln!("failed to read {}: {err}", target.display());
            2
        }
    }
}

fn cmd_compare_version(args: &[String]) -> i32 {
    if args.len() != 4 {
        eprintln!("usage: df-core compare-version <verA> <buildA> <verB> <buildB>");
        return 2;
    }
    match compare_app_versions(&args[0], &args[1], &args[2], &args[3]) {
        Ok(Ordering::Greater) => {
            println!("{{\"ok\":true,\"relation\":\"newer\",\"isNewer\":true}}");
            0
        }
        Ok(Ordering::Equal) => {
            println!("{{\"ok\":true,\"relation\":\"equal\",\"isNewer\":false}}");
            1
        }
        Ok(Ordering::Less) => {
            println!("{{\"ok\":true,\"relation\":\"older\",\"isNewer\":false}}");
            2
        }
        Err(err) => {
            println!("{{\"ok\":false,\"error\":\"{}\"}}", json_escape(&err));
            3
        }
    }
}

fn cmd_atomic_write(args: &[String]) -> i32 {
    if args.len() < 2 {
        eprintln!("usage: df-core atomic-write <target-path> <lock-path>");
        return 2;
    }
    let target = PathBuf::from(&args[0]);
    let lock = PathBuf::from(&args[1]);
    let mut buf = Vec::new();
    if let Err(err) = io::stdin().read_to_end(&mut buf) {
        eprintln!("stdin read error: {err}");
        return 2;
    }
    let _guard = match atomic::acquire_lock(&lock) {
        Ok(g) => g,
        Err(err) => {
            eprintln!("lock error: {err}");
            return 3;
        }
    };
    if let Err(err) = atomic::atomic_write_bytes(&target, &buf) {
        eprintln!("atomic write error: {err}");
        return 3;
    }
    println!("{{\"ok\":true}}");
    0
}

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    let code = match args.first().map(|s| s.as_str()) {
        Some("doctor") => cmd_doctor(),
        Some("classify-log") => cmd_classify_log(&args[1..]),
        Some("compare-version") => cmd_compare_version(&args[1..]),
        Some("atomic-write") => cmd_atomic_write(&args[1..]),
        _ => {
            eprintln!(
                "df-core (Rust)\nCommands:\n  doctor\n  classify-log <path | --project <name>>\n  compare-version <verA> <buildA> <verB> <buildB>\n  atomic-write <target-path> <lock-path>"
            );
            2
        }
    };
    process::exit(code);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn compares_versions_and_builds_correctly() {
        assert_eq!(
            compare_app_versions("0.2.4", "169", "0.2.4", "168").unwrap(),
            Ordering::Greater
        );
        assert_eq!(
            compare_app_versions("1.2.0", "206", "1.2.0", "206").unwrap(),
            Ordering::Equal
        );
        assert_eq!(
            compare_app_versions("1.6.2", "999", "1.6.3", "1").unwrap(),
            Ordering::Less
        );
    }

    #[test]
    fn classifies_disk_shortfall_compile_error_and_provider_503() {
        let disk = classify_log_text(r#"{"ok": false, "error": "용량 부족: shortfallGiB: 35.77"}"#);
        assert_eq!(disk.category, "disk_shortfall");
        assert!(disk.retryable);

        let swift_err = classify_log_text(
            "Swift Compiler Error (Xcode): Cannot find 'ruleId' in scope\n/tmp/IsleAppLimitBridge.swift:456:14",
        );
        assert_eq!(swift_err.category, "compile_error");
        assert!(!swift_err.retryable);

        let p503 = classify_log_text("Bad state: Only Chat 요청 거부 · HTTP 503");
        assert_eq!(p503.category, "provider_503");
        assert!(p503.retryable);

        let ok_log = classify_log_text("/usr/bin/codesign --force --sign ABC RiseSync.app\n** BUILD SUCCEEDED **\n✓ 설치 readback 확인: com.rogan.risesync 0.2.4+169");
        assert_eq!(ok_log.category, "success");
    }

    #[test]
    fn atomic_lock_and_write_roundtrip() {
        let dir = env::temp_dir().join(format!("df-core-test-{}", std::process::id()));
        let target = dir.join("queue.json");
        let lock = dir.join("queue.lock");
        let _guard = atomic::acquire_lock(&lock).unwrap();
        atomic::atomic_write_bytes(&target, b"{\"ok\":true}\n").unwrap();
        let read_back = fs::read_to_string(&target).unwrap();
        assert_eq!(read_back, "{\"ok\":true}\n");
        let _ = fs::remove_dir_all(&dir);
    }
}
