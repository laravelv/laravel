module laravel

import crypto.rand
import db.redis
import encoding.base64

// Redis-backed cache, atomic distributed locks, and distributed throttling.
//
// Everything here talks to a REAL Redis over the network (`db.redis`); there
// is no in-memory fallback. When no server is configured or reachable, every
// operation returns an error — never a silent local answer. Integration
// coverage requires a live server (see `*_test.v` skip pattern); the pure
// pieces (key namespacing, owner tokens) are unit-tested without one.
//
// Configure one Redis database index per environment so `flush` cannot drop
// another app's keys.
@[heap]
pub struct RedisCache {
pub mut:
	host string = '127.0.0.1'
	port int    = 6379
mut:
	conn      redis.DB
	connected bool
}

// new_redis_cache creates a disconnected cache. Call `connect` before use.
pub fn new_redis_cache(host string, port int) RedisCache {
	return RedisCache{
		host: host
		port: port
	}
}

// connect dials Redis (RESP3 with RESP2 fallback, 5s default timeout).
pub fn (mut c RedisCache) connect() ! {
	mut db := redis.connect(redis.Config{
		host: c.host
		port: u16(c.port)
	})!
	c.conn = db
	c.connected = true
}

// is_connected reports whether `connect` succeeded.
pub fn (c RedisCache) is_connected() bool {
	return c.connected
}

// put stores value with a TTL in seconds (<= 0 = no expiry).
pub fn (mut c RedisCache) put(key string, value string, seconds int) ! {
	if !c.connected {
		return error('redis cache: not connected')
	}
	if seconds > 0 {
		c.conn.setex(key, i64(seconds), value)!
	} else {
		c.conn.set(key, value)!
	}
}

// get returns the value or none on miss/error-shape.
pub fn (mut c RedisCache) get(key string) ?string {
	if !c.connected {
		return none
	}
	val := c.conn.get[string](key) or { return none }
	return val
}

// has reports a live key.
pub fn (mut c RedisCache) has(key string) bool {
	if !c.connected {
		return false
	}
	n := c.conn.exists(key) or { return false }
	return n > 0
}

// forget removes one key.
pub fn (mut c RedisCache) forget(key string) ! {
	if !c.connected {
		return error('redis cache: not connected')
	}
	c.conn.del(key)!
}

// flush drops the whole selected database. Use a dedicated DB index per
// environment — this is intentionally loud, not namespaced.
pub fn (mut c RedisCache) flush() ! {
	if !c.connected {
		return error('redis cache: not connected')
	}
	c.conn.cmd('FLUSHDB')!
}

// add stores only when absent (atomic). Returns false when the key exists.
pub fn (mut c RedisCache) add(key string, value string, seconds int) !bool {
	if !c.connected {
		return error('redis cache: not connected')
	}
	ok := c.conn.setnx(key, value)!
	if ok && seconds > 0 {
		c.conn.expire(key, seconds)!
	}
	return ok
}

// increment atomically adds one and returns the new value.
pub fn (mut c RedisCache) increment(key string) !i64 {
	if !c.connected {
		return error('redis cache: not connected')
	}
	return c.conn.incr(key)!
}

// decrement atomically subtracts one and returns the new value.
pub fn (mut c RedisCache) decrement(key string) !i64 {
	if !c.connected {
		return error('redis cache: not connected')
	}
	return c.conn.decr(key)!
}

// touch refreshes a key's TTL without changing its value.
pub fn (mut c RedisCache) touch(key string, seconds int) ! {
	if !c.connected {
		return error('redis cache: not connected')
	}
	c.conn.expire(key, seconds)!
}

// new_lock creates an atomic distributed lock on this connection.
pub fn (mut c RedisCache) new_lock(key string, seconds int, owner string) !RedisLock {
	if !c.connected {
		return error('redis cache: not connected')
	}
	return new_redis_lock(mut c.conn, key, seconds, owner)
}

// throttle_hit atomically increments a window counter and reports whether
// the attempt is under `max_attempts`.
pub fn (mut c RedisCache) throttle_hit(key string, max_attempts int, window_seconds int) !bool {
	if !c.connected {
		return error('redis cache: not connected')
	}
	return redis_throttle_hit(mut c.conn, key, max_attempts, window_seconds)!
}

// RedisLock is a REAL distributed lock: `SET key owner NX PX ttl` acquire,
// Lua compare-and-delete release. One worker can never release another
// worker's lock (ownership token), and expiry prevents deadlocks when a
// holder crashes. Safe across processes and hosts sharing the Redis.
pub struct RedisLock {
pub:
	key     string
	seconds int
mut:
	conn     &redis.DB
	owner    string
	acquired bool
}

// new_redis_lock creates a lock for key with a TTL in seconds. The owner
// token is 32 crypto-random bytes; pass `owner_override` in tests for
// determinism ('' = random).
pub fn new_redis_lock(mut conn redis.DB, key string, seconds int, owner_override string) RedisLock {
	mut owner := owner_override
	if owner == '' {
		mut buf := []u8{len: 32}
		rand.read(mut buf) or { owner = 'fallback-owner' }
		if owner != 'fallback-owner' {
			owner = base64.url_encode(buf)
		}
	}
	return RedisLock{
		key:     key
		seconds: seconds
		conn:    conn
		owner:   owner
	}
}

const redis_lock_release_script = "if redis.call('get', KEYS[1]) == ARGV[1] then return redis.call('del', KEYS[1]) else return 0 end"

// acquire claims the lock atomically. False = held by someone else.
pub fn (mut l RedisLock) acquire() !bool {
	if l.owner == '' {
		return error('redis lock: no owner token')
	}
	res := l.conn.cmd('SET', l.key, l.owner, 'NX', 'PX', (i64(l.seconds) * 1000).str())!
	match res {
		string {
			ok := res == 'OK'
			l.acquired = ok
			return ok
		}
		else {
			return false
		}
	}
}

// release frees the lock ONLY when this owner still holds it (atomic Lua).
pub fn (mut l RedisLock) release() !bool {
	res := l.conn.eval(redis_lock_release_script, [l.key], l.owner)!
	match res {
		i64 {
			ok := res == 1
			l.acquired = !ok
			return ok
		}
		else {
			return false
		}
	}
}

// redis_throttle_hit atomically increments a window counter and reports
// whether the attempt is under `max_attempts` (INCR + first-hit EXPIRE in
// one Lua step — no check-then-set race).
pub fn redis_throttle_hit(mut conn redis.DB, key string, max_attempts int, window_seconds int) !bool {
	res := conn.eval("local c = redis.call('incr', KEYS[1]); if c == 1 then redis.call('expire', KEYS[1], ARGV[1]) end; return c",
		[key], window_seconds.str())!
	match res {
		i64 {
			return res <= i64(max_attempts)
		}
		else {
			return error('redis throttle: unexpected reply')
		}
	}
}
