//! Removes the folders in which updates were prepared.
//!
//! Versions up to 1.1.14 made them beside the installation and left them there. The helper runs from its folder, so it cannot delete that folder itself.

use super::{
    OutcomeStatus, Plan, PreparedUpdate, canonical_file, helper_is_running, installation_target,
    read_json, read_outcome, swap,
};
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
    let application = running_application();
    std::thread::spawn(move || {
        for _ in 0..60 {
            directories.retain(|directory| !discard(directory, application.as_deref()));
            if directories.is_empty() {
                return;
            }
            std::thread::sleep(Duration::from_millis(500));
        }
    });
}

/// The folders that earlier updates left behind, except the active one: in the temporary folder if
/// OpenNOW closed before it could delete them, and beside the installation from versions up to
/// 1.1.14. Without an active one, this also removes the remains of an interrupted copy.
///
/// Only Windows shows the ones beside the installation to the user, and on macOS reading that
/// folder can ask for permission.
pub fn leftover_transactions(active: Option<&PreparedUpdate>, own: &Path) -> Vec<PathBuf> {
    // Linux prepares them in OpenNOW's own folder if programs cannot run in the temporary one.
    let directories = swap::work_directory(own)
        .into_iter()
        .chain([own.to_path_buf()]);
    #[cfg(windows)]
    let directories = directories.chain(installation().and_then(|target| {
        if active.is_none() {
            let _ = swap::remove_interrupted(&target);
        }
        target.parent().map(Path::to_path_buf)
    }));
    directories
        .flat_map(|directory| transactions_in(&directory, active))
        .collect()
}

fn running_application() -> Option<PathBuf> {
    canonical_file(Path::new(&std::env::var_os("OPENNOW_APP_EXECUTABLE")?)).ok()
}

#[cfg(windows)]
fn installation() -> Option<PathBuf> {
    use super::{InstallKind, launcher};
    let application = running_application()?;
    let kind = if launcher::launcher_of(&application).is_some() {
        InstallKind::WindowsExecutable
    } else {
        InstallKind::WindowsPortable
    };
    installation_target(kind, &application).ok()
}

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
        .filter(|path| is_transaction(path) && !may_be_preparing(path))
        .collect()
}

/// Another OpenNOW, with its own settings folder, can be preparing an update there right now.
fn may_be_preparing(directory: &Path) -> bool {
    let started = !matches!(status(directory), None | Some(OutcomeStatus::Prepared));
    !started
        && fs::metadata(directory)
            .and_then(|metadata| metadata.modified())
            .is_ok_and(|modified| {
                modified
                    .elapsed()
                    .is_ok_and(|age| age < Duration::from_secs(60 * 60))
            })
}

fn status(directory: &Path) -> Option<OutcomeStatus> {
    read_outcome(&directory.join("outcome.json"))
        .ok()
        .flatten()
        .map(|outcome| outcome.status)
}

/// Whether the running application is the one that this update was replacing.
fn is_installed(directory: &Path, application: Option<&Path>) -> bool {
    application.is_some_and(|application| {
        read_json::<Plan>(&directory.join("plan.json"), 64 * 1024).is_ok_and(|plan| {
            installation_target(plan.kind, application).is_ok_and(|target| target == plan.target)
        })
    })
}

fn is_transaction(path: &Path) -> bool {
    path.file_name()
        .and_then(|name| name.to_str())
        .and_then(|name| name.strip_prefix(PREFIX))
        .is_some_and(|id| id.len() == 32 && id.bytes().all(|byte| byte.is_ascii_hexdigit()))
        && fs::symlink_metadata(path).is_ok_and(|metadata| {
            // Linux keeps them in a folder that all users share.
            #[cfg(unix)]
            let own = std::os::unix::fs::MetadataExt::uid(&metadata) == unsafe { libc::geteuid() };
            #[cfg(not(unix))]
            let own = true;
            own && metadata.is_dir()
        })
}

/// Returns whether nothing is left to do for this folder.
fn discard(directory: &Path, application: Option<&Path>) -> bool {
    let prepared = PreparedUpdate {
        plan_path: directory.join("plan.json"),
        outcome_path: directory.join("outcome.json"),
        version: String::new(),
    };
    if !matches!(helper_is_running(&prepared), Ok(false)) {
        return !directory.exists();
    }
    let keep = match status(directory) {
        Some(OutcomeStatus::Completed | OutcomeStatus::RolledBack) => false,
        Some(OutcomeStatus::ManagedPending | OutcomeStatus::RebootRequired) => true,
        // It can be the only copy of the application after a failed rollback.
        _ => directory.join("previous").exists() && !is_installed(directory, application),
    };
    keep || fs::remove_dir_all(directory).is_ok() || !directory.exists()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::update_apply::{InstallKind, TransactionLock, UpdateOutcome, atomic_json};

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
            assert!(discard(&directory, None));
            assert_eq!(directory.exists(), !deleted, "{id}");
        }
    }

    #[test]
    fn deletes_an_interrupted_update_once_the_application_runs_again() {
        let root = tempfile::tempdir().unwrap();
        let root = fs::canonicalize(root.path()).unwrap();
        let application = root.join("OpenNOW/bin/OpenNOW.exe");
        let directory = transaction(&root, 1, Some(OutcomeStatus::AwaitingStartup));
        fs::write(directory.join("previous"), "application").unwrap();
        atomic_json(
            &directory.join("plan.json"),
            &Plan {
                schema_version: 1,
                version: "1.2.3".to_owned(),
                kind: InstallKind::WindowsPortable,
                package: directory.join("package"),
                target: root.join("OpenNOW"),
                application_executable: application.clone(),
                data_dir: root.join("settings"),
                processes: Vec::new(),
                nonce: String::new(),
                managed_identity: None,
            },
        )
        .unwrap();
        let other = root.join("Other/bin/OpenNOW.exe");
        assert!(discard(&directory, Some(&other)));
        assert!(directory.exists());
        assert!(discard(&directory, Some(&application)));
        assert!(!directory.exists());
    }

    #[test]
    fn leaves_a_folder_alone_while_its_update_may_still_be_prepared() {
        let root = tempfile::tempdir().unwrap();
        let directory = transaction(root.path(), 1, None);
        assert!(directory.exists());
        assert!(transactions_in(root.path(), None).is_empty());
        #[cfg(unix)]
        {
            let hours = Duration::from_secs(2 * 60 * 60);
            fs::File::open(&directory)
                .unwrap()
                .set_modified(std::time::SystemTime::now() - hours)
                .unwrap();
            assert_eq!(transactions_in(root.path(), None), [directory]);
        }
    }

    #[test]
    fn waits_for_the_running_helper() {
        let root = tempfile::tempdir().unwrap();
        let directory = transaction(root.path(), 1, Some(OutcomeStatus::Completed));
        let lock =
            TransactionLock::acquire(fs::File::create(directory.join("apply.lock")).unwrap())
                .unwrap();
        assert!(!discard(&directory, None));
        assert!(directory.join("outcome.json").exists());
        drop(lock);
        assert!(discard(&directory, None));
        assert!(!directory.exists());
    }
}
