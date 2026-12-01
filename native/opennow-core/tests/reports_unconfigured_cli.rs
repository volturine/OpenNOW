use serde_json::{Value, json};
use std::io::{BufRead, BufReader, Write};
use std::process::{Command, Stdio};
use std::sync::mpsc;
use std::time::Duration;

#[test]
fn builds_without_a_report_service_refuse_reports_and_analytics() {
    if option_env!("OPENNOW_REPORTS_API").is_some_and(|value| !value.trim().is_empty()) {
        return;
    }
    let directory = tempfile::tempdir().unwrap();
    let mut child = Command::new(env!("CARGO_BIN_EXE_opennow-core"))
        .args(["--data-dir", directory.path().to_str().unwrap()])
        .env_remove("OPENNOW_REPORTS_API")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .unwrap();
    let stdout = child.stdout.take().unwrap();
    let (sender, receiver) = mpsc::channel();
    let reader = std::thread::spawn(move || {
        for line in BufReader::new(stdout).lines() {
            let Ok(line) = line else { break };
            if sender
                .send(serde_json::from_str::<Value>(&line).unwrap())
                .is_err()
            {
                break;
            }
        }
    });
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        let mut respond = |id: &str, method: &str, params: Value| {
            writeln!(
                child.stdin.as_mut().unwrap(),
                "{}",
                json!({"type":"request","id":id,"method":method,"params":params})
            )
            .unwrap();
            loop {
                let message = receiver
                    .recv_timeout(Duration::from_secs(10))
                    .expect("core response timed out");
                if message["type"] == "response" && message["id"] == id {
                    return message;
                }
            }
        };
        for (id, method, params, code) in [
            (
                "feedback",
                "feedback.submit",
                json!({"category":"idea", "message":"Please add a dark mode", "includeSystemInfo":true}),
                "feedback_failed",
            ),
            (
                "bug",
                "bug_report.submit",
                json!({"title":"Stream stops after a minute",
                    "description":"The stream stops after about a minute every time I launch a game.",
                    "includeDiagnostics":false}),
                "bug_report_failed",
            ),
        ] {
            let response = respond(id, method, params);
            assert_eq!(response["ok"], false, "{response}");
            assert_eq!(response["error"]["code"], code);
            assert!(
                response["error"]["message"]
                    .as_str()
                    .unwrap()
                    .starts_with("Problem reports are not configured in this build"),
                "{response}"
            );
        }
        let response = respond(
            "analytics",
            "analytics.track",
            json!({"event":"app_opened", "uiSurface":"desktop", "runtimeCapabilities":{}}),
        );
        assert_eq!(response["ok"], true, "{response}");
        assert_eq!(
            response["result"],
            json!({"accepted":false, "reason":"not_configured"})
        );
    }));
    let _ = child.kill();
    child.wait().unwrap();
    reader.join().unwrap();
    assert!(!directory.path().join("reports/pending").exists());
    assert!(!directory.path().join("analytics/spool.jsonl").exists());
    if let Err(panic) = result {
        std::panic::resume_unwind(panic);
    }
}
