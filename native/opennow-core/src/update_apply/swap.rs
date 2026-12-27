//! Moves files between the system's temporary folder, where an update is prepared, and the
//! installation, which can be on another volume.

use super::{bundle, make_executable, rename_synced, sync_directory};
use std::fs;
use std::path::{Path, PathBuf};
use std::time::Duration;

/// Where updates are prepared: out of the user's sight, and never beside the application.
///
/// The helper starts there, so on Linux systems that forbid this it is the application's own
/// update folder.
pub(super) fn work_directory(own: &Path) -> Result<PathBuf, String> {
    // /tmp is often held in memory, which is too small for several copies of the application.
    #[cfg(target_os = "linux")]
    let directory = std::env::var_os("TMPDIR")
        .filter(|path| !path.is_empty())
        .map_or_else(|| PathBuf::from("/var/tmp"), PathBuf::from);
    #[cfg(not(target_os = "linux"))]
    let directory = std::env::temp_dir();
    #[cfg(target_os = "linux")]
    let directory = if allows_programs(&directory) {
        directory
    } else {
        own.to_path_buf()
    };
    let _ = own;
    fs::canonicalize(&directory)
        .map_err(|error| format!("Cannot open the temporary folder: {error}"))
}

#[cfg(target_os = "linux")]
pub(super) fn allows_programs(directory: &Path) -> bool {
    use std::os::unix::ffi::OsStrExt;
    let Ok(path) = std::ffi::CString::new(directory.as_os_str().as_bytes()) else {
        return false;
    };
    let mut volume: libc::statvfs = unsafe { std::mem::zeroed() };
    let known = unsafe { libc::statvfs(path.as_ptr(), &mut volume) } == 0;
    known && volume.f_flag & libc::ST_NOEXEC == 0
}

/// Fails while the application is still open if its folder does not allow the replacement.
pub(super) fn require_writable(directory: &Path) -> Result<(), String> {
    #[cfg(unix)]
    let result = {
        use std::os::unix::ffi::OsStrExt;
        let path = std::ffi::CString::new(directory.as_os_str().as_bytes())
            .map_err(|error| error.to_string())?;
        if unsafe { libc::access(path.as_ptr(), libc::W_OK | libc::X_OK) } == 0 {
            Ok(())
        } else {
            Err(std::io::Error::last_os_error())
        }
    };
    #[cfg(windows)]
    let result = {
        use std::os::windows::fs::OpenOptionsExt;
        use windows_sys::Win32::Storage::FileSystem::{
            FILE_ADD_FILE, FILE_ADD_SUBDIRECTORY, FILE_FLAG_BACKUP_SEMANTICS,
        };
        fs::OpenOptions::new()
            .access_mode(FILE_ADD_FILE | FILE_ADD_SUBDIRECTORY)
            .custom_flags(FILE_FLAG_BACKUP_SEMANTICS)
            .open(directory)
            .map(|_| ())
    };
    result.map_err(|error| format!("Cannot write beside the installed application: {error}"))
}

/// Returns false, with nothing changed, if the two places are on different volumes.
pub(super) fn rename_within_volume(source: &Path, destination: &Path) -> Result<bool, String> {
    if destination.exists() {
        return Err("Update rename destination already exists".to_owned());
    }
    match fs::rename(source, destination) {
        Ok(()) => (),
        Err(error) if error.kind() == std::io::ErrorKind::CrossesDevices => return Ok(false),
        Err(error) => return Err(format!("Could not replace {}: {error}", source.display())),
    }
    sync_directory(source.parent().ok_or("Missing source parent")?)?;
    sync_directory(destination.parent().ok_or("Missing destination parent")?)?;
    Ok(true)
}

/// Copies an application so that the destination only ever holds a complete one.
pub(super) fn copy_complete(source: &Path, destination: &Path) -> Result<(), String> {
    let partial = beside(destination, "partial");
    super::remove_path(&partial)?;
    copy(source, &partial)
        .and_then(|_| rename_synced(&partial, destination))
        .inspect_err(|_| {
            let _ = super::remove_path(&partial);
        })
}

/// Replaces the target with a copy of an application from another volume.
///
/// The copy is finished before the target is touched, so the target is missing only between two
/// renames.
pub(super) fn replace_across_volumes(source: &Path, target: &Path) -> Result<(), String> {
    let new = copy_beside(source, target)?;
    swap_in(&new, target)
}

/// Copies an application to the volume of the target, which it leaves alone.
pub(super) fn copy_beside(source: &Path, target: &Path) -> Result<PathBuf, String> {
    let new = beside(target, "new");
    remove_interrupted(target)?;
    copy_complete(source, &new)?;
    Ok(new)
}

/// Removes what an interrupted replacement across volumes left beside the target.
pub(super) fn remove_interrupted(target: &Path) -> Result<(), String> {
    for purpose in ["partial", "new", "old"] {
        super::remove_path(&beside(target, purpose))?;
    }
    Ok(())
}

/// Replaces the target with the copy made beside it.
pub(super) fn swap_in(new: &Path, target: &Path) -> Result<(), String> {
    let old = beside(target, "old");
    let replaced = target.exists();
    let result = if replaced {
        rename_synced(target, &old)
    } else {
        Ok(())
    }
    .and_then(|_| {
        rename_synced(new, target).inspect_err(|_| {
            if replaced && !target.exists() {
                let _ = rename_synced(&old, target);
            }
        })
    });
    if result.is_err() {
        let _ = super::remove_path(new);
        return result;
    }
    // Windows does not delete an executable before its process, here the launcher, has ended.
    for _ in 0..100 {
        if super::remove_path(&old).is_ok() {
            break;
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    Ok(())
}

fn beside(path: &Path, purpose: &str) -> PathBuf {
    path.with_file_name(format!("{}{purpose}", super::leftovers::PREFIX))
}

fn copy(source: &Path, destination: &Path) -> Result<(), String> {
    if source.is_dir() {
        return bundle::copy_tree(
            source,
            destination,
            &mut bundle::CopyBudget::new(),
            // A Windows folder can hold the user's own files, which keep their permissions.
            if cfg!(windows) {
                bundle::CopyPolicy::UserData
            } else {
                bundle::CopyPolicy::Bundle
            },
        );
    }
    super::copy_synced(source, destination)?;
    make_executable(destination)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn names(directory: &Path) -> Vec<String> {
        let mut names: Vec<_> = fs::read_dir(directory)
            .unwrap()
            .map(|entry| entry.unwrap().file_name().into_string().unwrap())
            .collect();
        names.sort();
        names
    }

    #[test]
    fn a_copied_replacement_leaves_nothing_else_beside_the_application() {
        let root = tempfile::tempdir().unwrap();
        let work = tempfile::tempdir().unwrap();
        let (source, target) = (work.path().join("payload"), root.path().join("OpenNOW.exe"));
        fs::write(&source, "new").unwrap();
        fs::write(&target, "old").unwrap();
        for purpose in ["partial", "new", "old"] {
            fs::write(beside(&target, purpose), "interrupted").unwrap();
        }
        replace_across_volumes(&source, &target).unwrap();
        assert_eq!(fs::read(&target).unwrap(), b"new");
        assert_eq!(names(root.path()), ["OpenNOW.exe"]);

        fs::remove_file(&target).unwrap();
        replace_across_volumes(&source, &target).unwrap();
        assert_eq!(fs::read(&target).unwrap(), b"new");
    }

    #[test]
    fn a_failed_copy_leaves_the_application_alone() {
        let root = tempfile::tempdir().unwrap();
        let target = root.path().join("OpenNOW.exe");
        fs::write(&target, "old").unwrap();
        assert!(replace_across_volumes(&root.path().join("missing"), &target).is_err());
        assert_eq!(fs::read(&target).unwrap(), b"old");
        assert_eq!(names(root.path()), ["OpenNOW.exe"]);
    }

    #[cfg(unix)]
    #[test]
    fn a_read_only_folder_is_reported() {
        use std::os::unix::fs::PermissionsExt;
        let root = tempfile::tempdir().unwrap();
        require_writable(root.path()).unwrap();
        if unsafe { libc::geteuid() } == 0 {
            return;
        }
        fs::set_permissions(root.path(), fs::Permissions::from_mode(0o500)).unwrap();
        assert!(require_writable(root.path()).is_err());
        fs::set_permissions(root.path(), fs::Permissions::from_mode(0o700)).unwrap();
    }
}
