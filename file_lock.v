module laravel

import os

// FileLock is a cooperative cross-process mutex built on atomic directory
// creation (`mkdir` fails when the path exists — one winner, no check-then-
// set race). Use it around migrations, scheduler sweeps, and one-off
// bootstrapping on shared filesystems. It is NOT a distributed lock across
// hosts without a shared filesystem — use `RedisLock` there.
pub struct FileLock {
pub:
	path string
}

// acquire_file_lock claims the lock or returns an error when held.
pub fn acquire_file_lock(path string) !FileLock {
	os.mkdir(path) or { return error('file lock: held by another process (${path})') }
	return FileLock{path}
}

// release frees the lock.
pub fn (l FileLock) release() {
	os.rmdir(l.path) or {}
}

// with_file_lock runs work while holding the lock, always releasing.
pub fn with_file_lock(path string, work fn () !) ! {
	guard := acquire_file_lock(path)!
	work() or {
		guard.release()
		return err
	}
	guard.release()
}

// run_migrations_locked applies tracked migrations under a file lock so
// concurrent deploys never interleave batches. Returns newly applied names.
pub fn run_migrations_locked(mut orm ORM, dir string, lock_path string) ![]string {
	guard := acquire_file_lock(lock_path)!
	applied := run_migrations_tracked(mut orm, dir) or {
		guard.release()
		return err
	}
	guard.release()
	return applied
}
