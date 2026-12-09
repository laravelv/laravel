module laravel

import veb

// Throttle is an explicit per-key rate limiter over a `Cache` backend.
// Construct one value per policy (login, API, refresh) and call `check`
// with a stable key (`ip:<addr>`, `user:<id>`) at the top of the handler
// or middleware. Single-process when backed by the in-memory Cache —
// production multi-instance deployments must back it with the Redis cache
// (see `redis_store.v`) using the same key scheme.
pub struct Throttle {
pub:
	max_attempts   int
	window_seconds int
}

// new_throttle creates a policy allowing `max_attempts` per `window_seconds`.
pub fn new_throttle(max_attempts int, window_seconds int) Throttle {
	return Throttle{
		max_attempts:   max_attempts
		window_seconds: window_seconds
	}
}

// check records one attempt and returns true when under the limit.
pub fn (t Throttle) check(cache &Cache, key string) bool {
	ckey := 'ratelimit::' + key
	current := cache.get[int](ckey) or { 0 }
	if current >= t.max_attempts {
		return false
	}
	cache.put(ckey, '${current + 1}', t.window_seconds)
	return true
}

// remaining reports attempts left in the current window.
pub fn (t Throttle) remaining(cache &Cache, key string) int {
	current := cache.get[int]('ratelimit::' + key) or { 0 }
	rest := t.max_attempts - current
	if rest < 0 {
		return 0
	}
	return rest
}

// too_many_requests renders the 429 response with a `Retry-After` hint.
pub fn too_many_requests(mut ctx Context, retry_after_seconds int) veb.Result {
	ctx.res.header.set(.retry_after, retry_after_seconds.str())
	ctx.res.set_status(.too_many_requests)
	return ctx.text('Too Many Requests')
}
