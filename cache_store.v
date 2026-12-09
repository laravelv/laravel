module laravel

import os
import time

// FileCache is a filesystem-backed string cache with per-key TTL files.
// Each key maps to `<dir>/<safe key>.cache` holding `expires_at\nvalue`.
pub struct FileCache {
pub:
	dir string
}

// new_file_cache creates a file cache rooted at dir.
pub fn new_file_cache(dir string) FileCache {
	return FileCache{
		dir: dir
	}
}

fn (c FileCache) path_for(key string) string {
	mut safe := key.replace('/', '_').replace('\\', '_').replace('..', '_').replace(':', '_')
	if safe == '' {
		safe = 'empty'
	}
	return '${c.dir}/${safe}.cache'
}

// put stores value with a TTL in seconds (<= 0 means no expiry).
pub fn (c FileCache) put(key string, value string, seconds int) ! {
	os.mkdir_all(c.dir)!
	mut expires := i64(0)
	if seconds > 0 {
		expires = time.now().unix() + seconds
	}
	os.write_file(c.path_for(key), '${expires}\n${value}')!
}

// get returns the value or none on miss/expiry.
pub fn (c FileCache) get(key string) ?string {
	content := os.read_file(c.path_for(key)) or { return none }
	nl := content.index('\n') or { return none }
	expires := content[..nl].i64()
	if expires > 0 && time.now().unix() > expires {
		os.rm(c.path_for(key)) or {}
		return none
	}
	return content[nl + 1..]
}

// has reports a live (non-expired) entry.
pub fn (c FileCache) has(key string) bool {
	_ = c.get(key) or { return false }
	return true
}

// forget removes one key.
pub fn (c FileCache) forget(key string) {
	os.rm(c.path_for(key)) or {}
}

// flush removes every `.cache` file in dir.
pub fn (c FileCache) flush() {
	files := os.ls(c.dir) or { return }
	for f in files {
		if f.ends_with('.cache') {
			os.rm('${c.dir}/${f}') or {}
		}
	}
}

// keys lists cached keys (without suffix).
pub fn (c FileCache) keys() []string {
	files := os.ls(c.dir) or { return []string{} }
	mut out := []string{}
	for f in files {
		if f.ends_with('.cache') {
			out << f.all_before('.cache')
		}
	}
	out.sort()
	return out
}

// TaggedCache namespaces an in-memory Cache under a tag prefix so groups
// of keys can be flushed together.
pub struct TaggedCache {
pub:
	tag string
mut:
	inner &Cache
}

// new_tagged_cache wraps an existing Cache with a tag namespace.
pub fn new_tagged_cache(mut inner Cache, tag string) TaggedCache {
	return TaggedCache{
		tag:   tag
		inner: inner
	}
}

fn (t TaggedCache) namespaced(key string) string {
	return '${t.tag}::${key}'
}

// put stores a tagged value.
pub fn (mut t TaggedCache) put(key string, value string, seconds int) {
	t.inner.put(t.namespaced(key), value, seconds)
}

// get reads a tagged value.
pub fn (t TaggedCache) get(key string) ?string {
	return t.inner.get[string](t.namespaced(key))
}

// has checks a tagged value.
pub fn (t TaggedCache) has(key string) bool {
	return t.inner.has(t.namespaced(key))
}

// forget removes one tagged key.
pub fn (mut t TaggedCache) forget(key string) {
	t.inner.forget(t.namespaced(key))
}

// flush_tag removes every key under this tag.
pub fn (mut t TaggedCache) flush_tag() {
	for k in t.inner.keys() {
		if k.starts_with('${t.tag}::') {
			t.inner.forget(k)
		}
	}
}

// CacheLock is a SINGLE-PROCESS in-memory lock backed by Cache.
// `acquire` succeeds only when no live lock exists; always `release`.
//
// NOT DISTRIBUTED: `acquire` is a non-atomic check-then-set. Two processes
// (or two hosts) can both observe "free" and both proceed — never use this
// to exclude queue workers, schedulers, or migrations across processes.
// It is suitable for in-process mutual exclusion in tests and single-process
// apps only. A Redis-backed lock with atomic SET NX + unique owner tokens +
// Lua-compared release is required for distributed use (tracked in
// WORKSPACE_PROGRESS.md).
pub struct CacheLock {
pub:
	key     string
	seconds int
mut:
	inner &Cache
	owner string
}

// new_cache_lock creates a lock for key with a TTL.
pub fn new_cache_lock(mut inner Cache, key string, seconds int) CacheLock {
	return CacheLock{
		key:     key
		seconds: seconds
		inner:   inner
	}
}

// acquire claims the lock for owner. Returns false when already held.
pub fn (mut l CacheLock) acquire(owner string) bool {
	if l.inner.has('lock::' + l.key) {
		return false
	}
	l.inner.put('lock::' + l.key, owner, l.seconds)
	l.owner = owner
	return true
}

// release frees the lock when held by owner.
pub fn (mut l CacheLock) release(owner string) bool {
	current := l.inner.get[string]('lock::' + l.key) or { return false }
	if current != owner {
		return false
	}
	l.inner.forget('lock::' + l.key)
	return true
}
