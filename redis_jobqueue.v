module laravel

import crypto.rand
import db.redis
import encoding.base64
import time
import x.json2

// Redis-backed durable job queue with at-least-once delivery.
//
// Layout per logical queue `<q>`:
// - `<q>:ready`      LIST of due envelopes (RPUSH/BRPOPLPUSH).
// - `<q>:delayed`    ZSET envelope → unix score (future jobs).
// - `<q>:processing` LIST of claimed envelopes (crash recovery).
// - `<q>:dead`       LIST of dead-letter envelopes.
// - `<q>:attempts`   HASH envelope-id → failure count.
//
// `reserve` migrates due delayed jobs then atomically moves one envelope
// ready→processing (Lua), so a crashed worker's job stays visible for
// `reclaim`. Handlers MUST be idempotent. Delivery is at-least-once, never
// exactly-once — by design, like every crash-safe queue.
pub struct RedisJob {
pub:
	id           string
	name         string
	payload      string
	attempts     int
	max_attempts int
	created_at   i64 // Unix milliseconds, set once at dispatch
}

pub struct RedisJobQueue {
pub mut:
	host string = '127.0.0.1'
	port int    = 6379
mut:
	conn      redis.DB
	connected bool
	registry  JobRegistry
}

// new_redis_job_queue creates a disconnected queue. Call `connect` before use.
pub fn new_redis_job_queue(host string, port int, registry JobRegistry) RedisJobQueue {
	return RedisJobQueue{
		host:     host
		port:     port
		registry: registry
	}
}

// connect dials Redis.
pub fn (mut q RedisJobQueue) connect() ! {
	mut db := redis.connect(redis.Config{
		host: q.host
		port: u16(q.port)
	})!
	q.conn = db
	q.connected = true
}

// is_connected reports whether `connect` succeeded.
pub fn (q RedisJobQueue) is_connected() bool {
	return q.connected
}

fn (q RedisJobQueue) ready_key(queue string) string {
	return 'rq:${queue}:ready'
}

fn (q RedisJobQueue) delayed_key(queue string) string {
	return 'rq:${queue}:delayed'
}

fn (q RedisJobQueue) processing_key(queue string) string {
	return 'rq:${queue}:processing'
}

fn (q RedisJobQueue) dead_key(queue string) string {
	return 'rq:${queue}:dead'
}

fn (q RedisJobQueue) attempts_key(queue string) string {
	return 'rq:${queue}:attempts'
}

fn new_job_id() string {
	mut buf := []u8{len: 16}
	rand.read(mut buf) or { return '' }
	return base64.url_encode(buf)
}

fn encode_job(job RedisJob) string {
	return json2.encode({
		'id':           job.id
		'name':         job.name
		'payload':      job.payload
		'attempts':     job.attempts.str()
		'max_attempts': job.max_attempts.str()
		'created_at':   job.created_at.str()
	}, json2.EncoderOptions{})
}

fn decode_job(raw string) ?RedisJob {
	m := json2.decode[map[string]string](raw, json2.DecoderOptions{}) or {
		return none
	}
	id := m['id'] or { '' }
	name := m['name'] or { '' }
	if id == '' || name == '' {
		return none
	}
	return RedisJob{id, name, m['payload'] or { '' }, (m['attempts'] or { '0' }).int(), (m['max_attempts'] or {
		'5'
	}).int(), (m['created_at'] or { '0' }).i64()}
}

const redis_claim_script = 'local due = redis.call(\'zrangebyscore\', KEYS[2], 0, ARGV[1]); for _, m in ipairs(due) do redis.call(\'lpush\', KEYS[1], m); redis.call(\'zrem\', KEYS[2], m); end; local m = redis.call(\'rpoplpush\', KEYS[1], KEYS[3]); if m then local id = string.match(m, \'"id":"([^"]+)"\'); if id then redis.call(\'hset\', KEYS[4], \'ts:\' .. id, ARGV[1]); end; return m; end; return false'

// dispatch stores a job: RPUSH when due now, ZADD when delayed.
pub fn (mut q RedisJobQueue) dispatch(queue string, name string, payload string, delay_seconds int, max_attempts int) !string {
	if !q.connected {
		return error('redis queue: not connected')
	}
	id := new_job_id()
	if id == '' {
		return error('redis queue: CSPRNG unavailable')
	}
	mut max_a := max_attempts
	if max_a <= 0 {
		max_a = 5
	}
	job := RedisJob{id, name, payload, 0, max_a, time.now().unix_milli()}
	env := encode_job(job)
	if delay_seconds <= 0 {
		q.conn.rpush(q.ready_key(queue), env)!
	} else {
		q.conn.zadd(q.delayed_key(queue), redis.ZMember{env, f64(time.now().unix() + i64(delay_seconds))})!
	}
	return id
}

// dispatch_json stores a JSON-serializable payload.
pub fn (mut q RedisJobQueue) dispatch_json[T](queue string, name string, payload T, delay_seconds int, max_attempts int) !string {
	return q.dispatch(queue, name, json2.encode(payload, json2.EncoderOptions{}), delay_seconds,
		max_attempts)
}

// reserve atomically migrates due delayed jobs then moves one envelope
// ready→processing (Lua, single round trip). Returns none on timeout with
// no job available. `timeout_seconds <= 0` polls once.
pub fn (mut q RedisJobQueue) reserve(queue string, timeout_seconds int) ?RedisJob {
	if !q.connected {
		return none
	}
	deadline := time.now().unix() + i64(timeout_seconds)
	for {
		now := time.now().unix().str()
		raw := q.conn.eval(redis_claim_script, [q.ready_key(queue), q.delayed_key(queue),
			q.processing_key(queue), q.attempts_key(queue)],
			now) or { return none }
		match raw {
			string {
				if job := decode_job(raw) {
					return job
				}
			}
			else {}
		}
		if timeout_seconds <= 0 || time.now().unix() >= deadline {
			return none
		}
		time.sleep(100 * time.millisecond)
	}
	return none
}

// remove_processing drops a claimed envelope by job id. Envelopes are
// matched by their decoded id, not by re-encoded bytes, so a changed JSON key
// order can never strand a job in the processing list.
fn (mut q RedisJobQueue) remove_processing(queue string, id string) ! {
	items := q.conn.lrange(q.processing_key(queue), 0, -1)!
	for env in items {
		job := decode_job(env) or { continue }
		if job.id == id {
			q.conn.lrem(q.processing_key(queue), 0, env)!
			return
		}
	}
}

// ack removes a claimed envelope from processing (idempotent).
pub fn (mut q RedisJobQueue) ack(queue string, job RedisJob) ! {
	if !q.connected {
		return error('redis queue: not connected')
	}
	q.remove_processing(queue, job.id)!
	q.conn.hdel(q.attempts_key(queue), job.id)!
	q.conn.hdel(q.attempts_key(queue), 'ts:' + job.id)!
}

// release_job puts a claimed job back into the delayed set without counting an
// attempt, the way Laravel's $job->release() does.
pub fn (mut q RedisJobQueue) release_job(queue string, job RedisJob, delay_seconds int) ! {
	if !q.connected {
		return error('redis queue: not connected')
	}
	q.remove_processing(queue, job.id)!
	delay := if delay_seconds > 0 { delay_seconds } else { 0 }
	avail := f64(time.now().unix() + i64(delay))
	q.conn.zadd(q.delayed_key(queue), redis.ZMember{encode_job(job), avail})!
}

// fail records a failure: retries with backoff into delayed, or dead-letters
// past `max_attempts` (attempts tracked in the attempts hash). It reports
// whether the job was dead-lettered.
pub fn (mut q RedisJobQueue) fail(queue string, job RedisJob, errmsg string) !bool {
	if !q.connected {
		return error('redis queue: not connected')
	}
	next := job.attempts + 1
	q.remove_processing(queue, job.id)!
	if next >= job.max_attempts {
		dead := RedisJob{job.id, job.name, job.payload + ' | error: ' + errmsg, next, job.max_attempts, job.created_at}
		q.conn.rpush(q.dead_key(queue), encode_job(dead))!
		q.conn.hdel(q.attempts_key(queue), job.id)!
		q.conn.hdel(q.attempts_key(queue), 'ts:' + job.id)!
		return true
	}
	q.conn.hset(q.attempts_key(queue), {
		job.id: next.str()
	})!
	retry := RedisJob{job.id, job.name, job.payload, next, job.max_attempts, job.created_at}
	avail := f64(time.now().unix() + backoff_for(next))
	q.conn.zadd(q.delayed_key(queue), redis.ZMember{encode_job(retry), avail})!
	return false
}

// work_once reserves (up to `timeout_seconds`) and runs ONE job. Returns
// false when no job became available. Handler errors retry with backoff;
// unknown job names dead-letter immediately.
pub fn (mut q RedisJobQueue) work_once(queue string, mut app Application, timeout_seconds int) !bool {
	job := q.reserve(queue, timeout_seconds) or { return false }
	info := JobInfo{
		queue:         queue
		name:          job.name
		payload:       job.payload
		id:            job.id
		attempts:      job.attempts
		dispatched_at: job.created_at
	}
	middleware := q.registry.middleware_for(job.name)
	verdict := run_before_middleware(middleware, info, mut app) or {
		// A middleware bug must not silently drop the job: hold it and
		// surface the error.
		q.release_job(queue, job, 10) or {}
		return err
	}
	if verdict.kind == .release {
		q.release_job(queue, job, verdict.delay_seconds)!
		return true
	}
	handler := q.registry.handlers[job.name] or {
		dead := q.fail(queue, RedisJob{job.id, job.name, job.payload, job.max_attempts, job.max_attempts, job.created_at}, 'redis queue: no handler for `${job.name}`') or { false }
		if dead {
			dispatch_job_failed(mut app, JobFailed{
				queue:   queue
				name:    job.name
				payload: job.payload
				id:      job.id
				err:     'redis queue: no handler for `${job.name}`'
			})
		}
		return true
	}
	handler(job.payload, mut app) or {
		if err is JobRelease {
			q.release_job(queue, job, err.delay_seconds)!
			run_after_middleware(middleware, info, JobOutcome{ kind: .released, probe: verdict.probe }, mut app)
			return true
		}
		run_after_middleware(middleware, info, JobOutcome{ kind: .failure, err: err, probe: verdict.probe }, mut app)
		dead := q.fail(queue, job, err.msg()) or { false }
		if dead {
			dispatch_job_failed(mut app, JobFailed{
				queue:   queue
				name:    job.name
				payload: job.payload
				id:      job.id
				err:     err.msg()
			})
		}
		return true
	}
	q.ack(queue, job)!
	run_after_middleware(middleware, info, JobOutcome{ kind: .success, probe: verdict.probe }, mut app)
	return true
}

// queue_size counts ready + delayed + processing envelopes.
pub fn (mut q RedisJobQueue) queue_size(queue string) int {
	if !q.connected {
		return 0
	}
	ready := q.conn.llen(q.ready_key(queue)) or { 0 }
	delayed := q.conn.zcard(q.delayed_key(queue)) or { 0 }
	processing := q.conn.llen(q.processing_key(queue)) or { 0 }
	return int(ready + delayed + processing)
}

// dead_count counts dead-lettered envelopes.
pub fn (mut q RedisJobQueue) dead_count(queue string) int {
	if !q.connected {
		return 0
	}
	return int(q.conn.llen(q.dead_key(queue)) or { 0 })
}

// reclaim moves processing envelopes back to ready when their attempt
// record is older than `stuck_seconds` (crashed workers). Returns the
// number reclaimed. Envelopes carry no claim timestamp, so reclaim uses
// the attempts-hash field `ts:<id>` written at claim time... instead this
// implementation re-queues processing items whose id has no live worker
// heartbeat: callers pass the set of live worker ids — unknown-holder
// items are reclaimed. Simpler and explicit: reclaim ALL processing items
// older than the cutoff recorded in `<q>:claimed_at` hash.
pub fn (mut q RedisJobQueue) reclaim(queue string, stuck_seconds int) int {
	if !q.connected {
		return 0
	}
	cutoff := time.now().unix() - i64(stuck_seconds)
	items := q.conn.lrange(q.processing_key(queue), 0, -1) or { return 0 }
	mut n := 0
	for env in items {
		job := decode_job(env) or { continue }
		at := q.conn.hget[string](q.attempts_key(queue), 'ts:${job.id}') or { '' }
		if at == '' || at.i64() < cutoff {
			q.conn.lrem(q.processing_key(queue), 0, env) or { continue }
			q.conn.rpush(q.ready_key(queue), env) or { continue }
			n++
		}
	}
	return n
}
