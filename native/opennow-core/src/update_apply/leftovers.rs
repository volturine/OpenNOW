//! Removes the folders in which updates were prepared.
//!
//! Versions up to 1.1.14 made them beside the installation and left them there. The helper runs from its folder, so it cannot delete that folder itself.

use super::{OutcomeStatus, PreparedUpdate, helper_is_running, read_outcome};
use std::fs;
use std::path::{Path, PathBuf};
use std::time::Duration;

pub(super) const PREFIX: &str = ".opennow-update-";

/// Deletes finished transaction folders in the background, once their helper has exited.
pub fn discard_transactions(directories: Vec<PathBuf>) {
    let mut directories: Vec<_> = directories
        .into_iter()
        .filter(|path| is_transaction(path))
        .collect();
    if directories.is_empty() {
        return;
    }
    std::thread::spawn(move || {
        for _ in 0..60 {
            directories.retain(|directory| !discard(directory));
            if directories.is_empty() {
                return;
            }
            std::thread::sleep(Duration::from_millis(500));
        }
    });
}

/// The folders that versions up to 1.1.14 left beside the installation, except the active one.
/// Without an active one, this also removes the remains of an interrupted copy.
///
/// Only Windows shows them to the user, and on macOS reading the folder can ask for permission.
pub fn leftover_transactions(active: Option<&PreparedUpdate>) -> Vec<PathBuf> {
    #[cfg(windows)]
    {
        let Some(target) = installation() else {
            return Vec::new();
        };
        if active.is_none() {
            let _ = super::swap::remove_interrupted(&target);
        }
        target
            .parent()
            .map(|directory| transactions_in(directory, active))
            .unwrap_or_default()
    }
    #[cfg(not(windows))]
    {
        let _ = active;
        Vec::new()
    }
}

#[cfg(windows)]
fn installation() -> Option<PathBuf> {
    use super::{InstallKind, canonical_file, installation_target, launcher};
    let application =
        canonical_file(Path::new(&std::env::var_os("OPENNOW_APP_EXECUTABLE")?)).ok()?;
    let kind = if launcher::launcher_of(&application).is_some() {
        InstallKind::WindowsExecutable
    } else {
        InstallKind::WindowsPortable
    };
    installation_target(kind, &application).ok()
}

#[cfg_attr(not(any(windows, test)), allow(dead_code))]
fn transactions_in(directory: &Path, active: Option<&PreparedUpdate>) -> Vec<PathBuf> {
    let active = active
        .and_then(|prepared| prepared.plan_path.parent())
        .and_then(Path::file_name);
    fs::read_dir(directory)
        .into_iter()
        .flatten()
        .flatten()
        .filter(|entry| Some(entry.file_name().as_os_str()) != active)
        .map(|entry| entry.path())
        .filter(|path| is_transaction(path))
        .collect()
}

fn is_transaction(path: &Path) -> bool {
    path.file_name()
        .and_then(|name| name.to_str())
        .and_then(|name| name.strip_prefix(PREFIX))
        .is_some_and(|id| id.len() == 32 && id.bytes().all(|byte| byte.is_ascii_hexdigit()))
        && fs::symlink_metadata(path).is_ok_and(|metadata| metadata.is_dir())
}

/// Returns whether nothing is left to do for this folder.
fn discard(directory: &Path) -> bool {
    let prepared = PreparedUpdate {
        plan_path: directory.join("plan.json"),
        outcome_path: directory.join("outcome.json"),
        version: String::new(),
    };
    if !matches!(helper_is_running(&prepared), Ok(false)) {
        return !directory.exists();
    }
    let status = read_outcome(&prepared.outcome_path)
        .ok()
        .flatten()
        .map(|outcome| outcome.status);
    let keep = match status {
        Some(OutcomeStatus::Completed | OutcomeStatus::RolledBack) => false,
        Some(OutcomeStatus::ManagedPending | OutcomeStatus::RebootRequired) => true,
        // It can be the only copy of the application after a failed rollback.
        _ => directory.join("previous").exists(),
    };
    keep || fs::remove_dir_all(directory).is_ok() || !directory.exists()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::update_apply::{TransactionLock, UpdateOutcome, atomic_json};

    fn transaction(root: &Path, id: u32, status: Option<OutcomeStatus>) -> PathBuf {
        let directory = root.join(format!("{PREFIX}{id:032x}"));
        fs::create_dir(&directory).unwrap();
        fs::write(directory.join("opennow-update-helper.exe"), "helper").unwrap();
        if let Some(status) = status {
            atomic_json(
                &directory.join("outcome.json"),
                &UpdateOutcome {
                    schema_version: 1,
                    version: "1.2.3".to_owned(),
                    status,
                    message: String::new(),
                    installed_version: None,
                    restarted_process: None,
                },
            )
            .unwrap();
        }
        directory
    }

    #[test]
    fn finds_only_inactive_transaction_folders() {
        let root = tempfile::tempdir().unwrap();
        let old = transaction(root.path(), 1, Some(OutcomeStatus::Completed));
        let active = transaction(root.path(), 2, Some(OutcomeStatus::Completed));
        fs::create_dir(root.path().join(".opennow-update-notes")).unwrap();
        fs::create_dir(root.path().join("Games")).unwrap();
        fs::write(root.path().join(format!("{PREFIX}{:032x}", 3)), "file").unwrap();
        let prepared = PreparedUpdate {
            plan_path: active.join("plan.json"),
            outcome_path: active.join("outcome.json"),
            version: "1.2.3".to_owned(),
        };
        assert_eq!(transactions_in(root.path(), Some(&prepared)), [old]);
        assert_eq!(transactions_in(root.path(), None).len(), 2);
    }

    #[test]
    fn deletes_finished_folders_but_never_the_only_copy_of_the_application() {
        let root = tempfile::tempdir().unwrap();
        for (id, status, previous, deleted) in [
            (1, Some(OutcomeStatus::Completed), true, true),
            (2, Some(OutcomeStatus::RolledBack), false, true),
            (3, Some(OutcomeStatus::Failed), false, true),
            (4, None, false, true),
            (5, Some(OutcomeStatus::Failed), true, false),
            (6, Some(OutcomeStatus::Installing), true, false),
            (7, None, true, false),
            (8, Some(OutcomeStatus::RebootRequired), false, false),
        ] {
            let directory = transaction(root.path(), id, status);
            if previous {
                fs::write(directory.join("previous"), "application").unwrap();
            }
            assert!(discard(&directory));
            assert_eq!(directory.exists(), !deleted, "{id}");
        }
    }

    #[test]
    fn waits_for_the_running_helper() {
        let root = tempfile::tempdir().unwrap();
        let directory = transaction(root.path(), 1, Some(OutcomeStatus::Completed));
        let lock =
            TransactionLock::acquire(fs::File::create(directory.join("apply.lock")).unwrap())
                .unwrap();
        assert!(!discard(&directory));
        assert!(directory.join("outcome.json").exists());
        drop(lock);
        assert!(discard(&directory));
        assert!(!directory.exists());
    }
}
