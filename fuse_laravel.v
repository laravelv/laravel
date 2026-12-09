module laravel

import time

// LaravelFuseEvents forwards Fuse state transitions to the Events dispatcher.
pub struct LaravelFuseEvents {
pub:
	app    &Application
	events &Events
}

// opened forwards a circuit opening.
pub fn (s LaravelFuseEvents) opened(event CircuitBreakerOpened) {
	s.events.dispatch(s.app, event)
}

// half_open forwards a circuit testing recovery.
pub fn (s LaravelFuseEvents) half_open(event CircuitBreakerHalfOpen) {
	s.events.dispatch(s.app, event)
}

// closed forwards a circuit recovering.
pub fn (s LaravelFuseEvents) closed(event CircuitBreakerClosed) {
	s.events.dispatch(s.app, event)
}

// FuseMiddleware protects a job with a service's circuit breaker. While
// closed, the job runs and its outcome is recorded. While open, the job is
// released without running. While half-open, the recovery strategy decides
// whether this job is the probe.
//
// ```v
// reg.register_with_middleware('charge', charge_handler, [
//     laravel.FuseMiddleware{ service: 'stripe' },
// ])
// ```
pub struct FuseMiddleware {
pub:
	service string
	// release overrides the job's release delay while the circuit is open.
	release int
	// window overrides the service's failure-tracking window.
	window int
	// job_timeout keeps the probe lock longer than the job can run.
	job_timeout int
}

// before admits, holds or probes the job.
pub fn (m FuseMiddleware) before(info JobInfo, mut app Application) !JobVerdict {
	service := app.make[Fuse]()
	enabled := service.is_enabled() or { service.cfg.enabled }
	if !enabled {
		return proceed()
	}
	breaker := service.breaker_with(m.service, m.window, m.release, m.job_timeout)
	job := HeldJob{
		id:            info.id
		dispatched_at: if info.dispatched_at > 0 {
			info.dispatched_at
		} else {
			time.now().unix_milli()
		}
		name:          info.name
	}
	admission := breaker.admit(job) or {
		// A cache error must not burn the job's attempts: hold it.
		return release(breaker.release_seconds())
	}
	match admission {
		.probe {
			return JobVerdict{
				probe: true
			}
		}
		.hold {
			return release(breaker.release_seconds())
		}
		.run {
			return proceed()
		}
	}
}

// after records the attempt's outcome.
pub fn (m FuseMiddleware) after(info JobInfo, outcome JobOutcome, mut app Application) {
	_ = info
	service := app.make[Fuse]()
	breaker := service.breaker_with(m.service, m.window, m.release, m.job_timeout)
	match outcome.kind {
		.failure {
			if outcome.probe {
				breaker.record_probe_failure(outcome.err) or {}
			} else {
				breaker.record_failure(outcome.err) or {}
			}
		}
		else {
			breaker.record_success() or {}
		}
	}
}

// clear_failed_probe_candidate drops a dead job's probe candidacy, so the next
// held job takes over instead of waiting for the candidate to expire. Register
// it for JobFailed: `evts.listen[laravel.JobFailed](laravel.clear_failed_probe_candidate)`.
pub fn clear_failed_probe_candidate(app &Application, event JobFailed) {
	f := app.make[Fuse]()
	prefix := f.cfg.cache_prefix
	service := f.store.get('${prefix}:${candidate_suffix}:${event.id}') or { return }
	forget_candidate(f.store, prefix, service, event.id) or {}
}

// RedisFuseStore shares Fuse's state across workers through Redis, with atomic
// counters and owner-checked locks.
@[heap]
struct RedisFuseState {
mut:
	locks map[string]RedisLock
}

fn (mut s RedisFuseState) remember(key string, guard RedisLock) {
	s.locks[key] = guard
}

fn (mut s RedisFuseState) take(key string) ?RedisLock {
	mut guard := s.locks[key] or { return none }
	s.locks.delete(key)
	return guard
}

pub struct RedisFuseStore {
mut:
	cache &RedisCache
	state &RedisFuseState
}

// new_redis_fuse_store wraps a connected RedisCache.
pub fn new_redis_fuse_store(cache &RedisCache) RedisFuseStore {
	return RedisFuseStore{
		cache: cache
		state: &RedisFuseState{
			locks: map[string]RedisLock{}
		}
	}
}

// get returns a live value from Redis.
pub fn (s RedisFuseStore) get(key string) ?string {
	return s.cache.get(key)
}

// put stores a value with a TTL.
pub fn (s RedisFuseStore) put(key string, value string, ttl_seconds int) ! {
	s.cache.put(key, value, ttl_seconds)!
}

// forget removes a key.
pub fn (s RedisFuseStore) forget(key string) ! {
	s.cache.forget(key)!
}

// add stores only when the key is absent (atomic SET NX).
pub fn (s RedisFuseStore) add(key string, value string, ttl_seconds int) !bool {
	return s.cache.add(key, value, ttl_seconds)!
}

// increment atomically adds one.
pub fn (s RedisFuseStore) increment(key string) !i64 {
	return s.cache.increment(key)!
}

// touch refreshes a key's TTL.
pub fn (s RedisFuseStore) touch(key string, ttl_seconds int) ! {
	s.cache.touch(key, ttl_seconds)!
}

// acquire_lock claims a distributed lock with an owner token.
pub fn (s RedisFuseStore) acquire_lock(key string, ttl_seconds int) !bool {
	mut guard := s.cache.new_lock(key, ttl_seconds, '')!
	acquired := guard.acquire()!
	if acquired {
		s.state.remember(key, guard)
	}
	return acquired
}

// release_lock frees a lock only when this store still owns it.
pub fn (s RedisFuseStore) release_lock(key string) ! {
	mut guard := s.state.take(key) or { return }
	guard.release() or {}
}

// FileFuseStore keeps Fuse's state in a FileCache directory, for workers that
// share one filesystem. Its check-then-set operations are not atomic; use
// Redis when several workers may probe at once.
@[heap]
struct FileFuseState {
mut:
	locks map[string]i64
}

fn (mut s FileFuseState) remember(key string, expires_at i64) {
	s.locks[key] = expires_at
}

fn (mut s FileFuseState) take(key string) i64 {
	expires := s.locks[key] or { 0 }
	s.locks.delete(key)
	return expires
}

pub struct FileFuseStore {
mut:
	cache FileCache
	state &FileFuseState
}

// new_file_fuse_store wraps a FileCache directory.
pub fn new_file_fuse_store(cache FileCache) FileFuseStore {
	return FileFuseStore{
		cache: cache
		state: &FileFuseState{
			locks: map[string]i64{}
		}
	}
}

// get returns a live value from the file cache.
pub fn (s FileFuseStore) get(key string) ?string {
	return s.cache.get(key)
}

// put stores a value with a TTL.
pub fn (s FileFuseStore) put(key string, value string, ttl_seconds int) ! {
	s.cache.put(key, value, ttl_seconds)!
}

// forget removes a key.
pub fn (s FileFuseStore) forget(key string) ! {
	s.cache.forget(key)
}

// add stores only when the key is absent (non-atomic on files).
pub fn (s FileFuseStore) add(key string, value string, ttl_seconds int) !bool {
	if s.cache.has(key) {
		return false
	}
	s.cache.put(key, value, ttl_seconds)!
	return true
}

// increment adds one (non-atomic); the breaker touches the TTL right after.
pub fn (s FileFuseStore) increment(key string) !i64 {
	next := (s.cache.get(key) or { '0' }).i64() + 1
	s.cache.put(key, next.str(), 0)!
	return next
}

// touch refreshes a key's TTL.
pub fn (s FileFuseStore) touch(key string, ttl_seconds int) ! {
	value := s.cache.get(key) or { return }
	s.cache.put(key, value, ttl_seconds)!
}

// acquire_lock claims a lock until its TTL expires (non-atomic on files).
pub fn (s FileFuseStore) acquire_lock(key string, ttl_seconds int) !bool {
	now := time.now().unix()
	if expires := s.cache.get(key) {
		if expires.i64() > now {
			return false
		}
	}
	expires_at := now + i64(ttl_seconds)
	s.cache.put(key, expires_at.str(), ttl_seconds)!
	s.state.remember(key, expires_at)
	return true
}

// release_lock frees the lock while this store still holds it.
pub fn (s FileFuseStore) release_lock(key string) ! {
	expires := s.state.take(key)
	if expires > time.now().unix() {
		s.cache.forget(key)
	}
}
