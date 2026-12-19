use std::fs::{File, OpenOptions};
use std::path::{Path, PathBuf};

use crate::error::{PgitError, Result};

/// RAII guard for a cross-platform advisory file lock (shared or exclusive).
pub struct LockGuard {
    _file: File,
    path: PathBuf,
}

impl LockGuard {
    pub fn path(&self) -> &Path {
        &self.path
    }
}

impl Drop for LockGuard {
    fn drop(&mut self) {
        // Best-effort unlock; closing the handle also releases the lock.
        let _ = self._file.unlock();
    }
}

/// Acquire a shared (`LOCK_SH`) lock for concurrent local clones/reads.
pub fn lock_shared(lock_path: &Path) -> Result<LockGuard> {
    acquire_lock(lock_path, false)
}

/// Acquire an exclusive (`LOCK_EX`) lock for cache init, remote fetch, GC, or removal.
pub fn lock_exclusive(lock_path: &Path) -> Result<LockGuard> {
    acquire_lock(lock_path, true)
}

fn acquire_lock(lock_path: &Path, exclusive: bool) -> Result<LockGuard> {
    if let Some(parent) = lock_path.parent() {
        std::fs::create_dir_all(parent)?;
    }

    let file = OpenOptions::new()
        .create(true)
        .read(true)
        .write(true)
        .truncate(false)
        .open(lock_path)
        .map_err(|source| PgitError::Lock {
            path: lock_path.to_path_buf(),
            source,
        })?;

    loop {
        let res = if exclusive {
            file.lock()
        } else {
            file.lock_shared()
        };
        match res {
            Ok(()) => {
                return Ok(LockGuard {
                    _file: file,
                    path: lock_path.to_path_buf(),
                });
            }
            Err(err) if err.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(source) => {
                return Err(PgitError::Lock {
                    path: lock_path.to_path_buf(),
                    source,
                });
            }
        }
    }
}

/// Check if a lock file is currently exclusively held (non-blocking probe for `pgit doctor`/`status`).
pub fn is_exclusively_locked(lock_path: &Path) -> bool {
    let Ok(file) = OpenOptions::new().read(true).open(lock_path) else {
        return false;
    };
    match file.try_lock_shared() {
        Ok(()) => {
            let _ = file.unlock();
            false
        }
        Err(_) => true,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    };
    use std::time::Duration;
    use tempfile::TempDir;

    #[test]
    fn exclusive_lock_serializes_threads_and_reports_locked() {
        let tmp = TempDir::new().unwrap();
        let lock_path = tmp.path().join("locks/test.lock");

        let guard = lock_exclusive(&lock_path).unwrap();
        assert!(is_exclusively_locked(&lock_path));

        let acquired = Arc::new(AtomicBool::new(false));
        let acquired_clone = Arc::clone(&acquired);
        let lock_path_clone = lock_path.clone();

        let handle = std::thread::spawn(move || {
            let _g = lock_exclusive(&lock_path_clone).unwrap();
            acquired_clone.store(true, Ordering::SeqCst);
        });

        std::thread::sleep(Duration::from_millis(50));
        assert!(
            !acquired.load(Ordering::SeqCst),
            "second exclusive lock must block while first is held"
        );

        drop(guard);
        handle.join().unwrap();
        assert!(acquired.load(Ordering::SeqCst));
        assert!(!is_exclusively_locked(&lock_path));
    }

    #[test]
    fn shared_locks_allow_concurrent_readers() {
        let tmp = TempDir::new().unwrap();
        let lock_path = tmp.path().join("locks/shared.lock");

        let _g1 = lock_shared(&lock_path).unwrap();
        let _g2 = lock_shared(&lock_path).unwrap();
        assert!(!is_exclusively_locked(&lock_path));
    }
}
