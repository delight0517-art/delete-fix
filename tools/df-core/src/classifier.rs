#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FailureClassification {
    pub category: &'static str,
    pub retryable: bool,
    pub summary: String,
    pub recovery_action: &'static str,
    pub evidence_line: String,
}

pub fn json_escape(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 8);
    for ch in s.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => {
                out.push_str(&format!("\\u{:04x}", c as u32));
            }
            c => out.push(c),
        }
    }
    out
}

impl FailureClassification {
    pub fn to_json(&self) -> String {
        format!(
            "{{\"category\":\"{}\",\"retryable\":{},\"summary\":\"{}\",\"recoveryAction\":\"{}\",\"evidenceLine\":\"{}\"}}",
            self.category,
            self.retryable,
            json_escape(&self.summary),
            self.recovery_action,
            json_escape(&self.evidence_line),
        )
    }
}

pub fn classify_log_text(text: &str) -> FailureClassification {
    let lines: Vec<&str> = text.lines().collect();

    // 0. Check explicit success markers first so normal codesign/build lines are not misclassified
    let has_readback = text.contains("설치 readback 확인");
    let has_build_succeeded =
        text.contains("** BUILD SUCCEEDED **") || text.contains("✓ Built build/");
    let has_fatal = text.contains("Failed to build")
        || text.contains("** BUILD FAILED **")
        || text.contains("Encountered error while building");
    if has_readback || (has_build_succeeded && !has_fatal) {
        return FailureClassification {
            category: "success",
            retryable: false,
            summary: "Build/deploy succeeded".to_string(),
            recovery_action: "none",
            evidence_line: lines
                .iter()
                .rev()
                .find(|l| !l.trim().is_empty())
                .map(|l| l.trim().chars().take(240).collect())
                .unwrap_or_default(),
        };
    }

    // 1. Storage-guard / disk shortfall
    for line in lines.iter().rev() {
        let lower = line.to_ascii_lowercase();
        if line.contains("용량 부족")
            || lower.contains("enospc")
            || lower.contains("no space left on device")
            || lower.contains("shortfallgib")
        {
            return FailureClassification {
                category: "disk_shortfall",
                retryable: true,
                summary: "Insufficient free disk space for build peak requirement".to_string(),
                recovery_action: "run_byproduct_cleaner_and_storage_guard",
                evidence_line: line.trim().chars().take(240).collect(),
            };
        }
    }

    // 2. Swift / Xcode / Dart compile error
    for line in &lines {
        if line.contains("Swift Compiler Error")
            || line.contains(": error: ")
            || line.contains("Error: ")
                && (line.contains(".dart:") || line.contains(".swift:") || line.contains(".rs:"))
        {
            return FailureClassification {
                category: "compile_error",
                retryable: false,
                summary: "Source compiler error blocked build".to_string(),
                recovery_action: "fix_source_compile_error",
                evidence_line: line.trim().chars().take(240).collect(),
            };
        }
    }

    // 3. OnlyChat / AI repair provider 503 or failure
    for line in lines.iter().rev() {
        let lower = line.to_ascii_lowercase();
        if lower.contains("http 503")
            || lower.contains("provider_failure")
            || lower.contains("only chat 요청 거부")
            || lower.contains("only chat 응답 실패")
        {
            return FailureClassification {
                category: "provider_503",
                retryable: true,
                summary: "Repair provider returned 503/provider_failure; apply exponential backoff"
                    .to_string(),
                recovery_action: "backoff_and_use_direct_local_repair",
                evidence_line: line.trim().chars().take(240).collect(),
            };
        }
    }

    // 4. Signing / provisioning error (only actual error phrases, not normal codesign invocations)
    for line in lines.iter().rev() {
        let lower = line.to_ascii_lowercase();
        if lower.contains("errsec")
            || lower.contains("no signing certificate")
            || lower.contains("code signing is required")
            || lower.contains("requires a development team")
            || lower.contains("codesign failed")
            || (lower.contains("provisioning profile")
                && (lower.contains("error")
                    || lower.contains("failed")
                    || lower.contains("doesn't")))
        {
            return FailureClassification {
                category: "signing_error",
                retryable: false,
                summary: "Code signing or provisioning profile failure".to_string(),
                recovery_action: "check_signing_identity_and_profile",
                evidence_line: line.trim().chars().take(240).collect(),
            };
        }
    }

    // 5. Device offline / devicectl / usbmuxd
    for line in lines.iter().rev() {
        let lower = line.to_ascii_lowercase();
        if lower.contains("device is not connected")
            || lower.contains("no device found")
            || lower.contains("usbmux")
            || lower.contains("coredevice")
                && (lower.contains("unavailable") || lower.contains("timeout"))
        {
            return FailureClassification {
                category: "device_offline",
                retryable: true,
                summary: "Target iOS device unavailable; keep candidate queued for reconnect"
                    .to_string(),
                recovery_action: "queue_for_reconnect_auto_install",
                evidence_line: line.trim().chars().take(240).collect(),
            };
        }
    }

    // 6. Version downgrade guard
    for line in lines.iter().rev() {
        let lower = line.to_ascii_lowercase();
        if lower.contains("downgrade") || line.contains("버전 다운그레이드") {
            return FailureClassification {
                category: "version_downgrade",
                retryable: false,
                summary: "Candidate version/build is not newer than installed build".to_string(),
                recovery_action: "bump_version_and_rebuild",
                evidence_line: line.trim().chars().take(240).collect(),
            };
        }
    }

    FailureClassification {
        category: "unknown_failure",
        retryable: false,
        summary: "Unclassified failure in log".to_string(),
        recovery_action: "inspect_full_log",
        evidence_line: lines
            .iter()
            .rev()
            .find(|l| !l.trim().is_empty())
            .map(|l| l.trim().chars().take(240).collect())
            .unwrap_or_default(),
    }
}
