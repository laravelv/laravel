module laravel

import time
import x.json2

// Durable database-backed queue over SQLite.
//
// Delivery is AT-LEAST-ONCE: a crashed worker's reservation is reclaimed by
// `reclaim_stuck`, so handlers MUST be idempotent. Jobs are named payloads:
// `dispatch` stores JSON, `work_once` atomically reserves one row
// (`BEGIN IMMEDIATE` + claim inside the transaction), runs the registered
// handler, then deletes, retries with exponential backoff, or dead-letters
// into `failed_jobs`.
//
// ```v
// mut reg := laravel.new_job_registry()
// reg.register('welcome_email', fn (payload string, mut app laravel.Application) ! {
//     // decode payload, send mail
// })
// mut dq := laravel.new_db_queue(mut orm, reg)!
// dq.dispatch('default', 'welcome_email', '{"to":"a@x.io"}', 0, 5)!
// dq.work_once('default', 'worker-1', mut app)!
// ```
pub type JobHandler = fn (payload string, mut app Application) !

pub struct JobRegistry {
mut:
	handlers   map[string]JobHandler
	middleware map[string][]JobMiddleware
}

// new_job_registry creates an empty handler registry.
pub fn new_job_registry() JobRegistry {
	return JobRegistry{
		handlers:   map[string]JobHandler{}
		middleware: map[string][]JobMiddleware{}
	}
}

// register maps a job name to its handler (overwrites on re-register).
pub fn (mut r JobRegistry) register(name string, handler JobHandler) {
	r.handlers[name] = handler
}

// register_with_middleware maps a job name to its handler and the middleware
// wrapped around every attempt (overwrites on re-register).
pub fn (mut r JobRegistry) register_with_middleware(name string, handler JobHandler, middleware []JobMiddleware) {
	r.handlers[name] = handler
	r.middleware[name] = middleware
}

// middleware_for returns the middleware registered for a job name.
pub fn (r JobRegistry) middleware_for(name string) []JobMiddleware {
	return r.middleware[name] or { []JobMiddleware{} }
}

// has reports whether a handler exists for name.
pub fn (r JobRegistry) has(name string) bool {
	return name in r.handlers
}

// DbQueue persists jobs in SQLite tables `jobs` / `failed_jobs`.
pub struct DbQueue {
mut:
	orm      ORM
	registry JobRegistry
}

// new_db_queue creates the tables when missing and returns the queue.
pub fn new_db_queue(mut orm ORM, registry JobRegistry) !DbQueue {
	orm.exec_raw('CREATE TABLE IF NOT EXISTS jobs (id INTEGER PRIMARY KEY AUTOINCREMENT, queue TEXT NOT NULL, name TEXT NOT NULL, payload TEXT NOT NULL, available_at INTEGER NOT NULL, attempts INTEGER NOT NULL DEFAULT 0, max_attempts INTEGER NOT NULL DEFAULT 5, created_at INTEGER NOT NULL, reserved_at INTEGER NOT NULL DEFAULT 0, reserved_by TEXT NOT NULL DEFAULT "")')!
	orm.exec_raw('CREATE TABLE IF NOT EXISTS failed_jobs (id INTEGER PRIMARY KEY AUTOINCREMENT, queue TEXT NOT NULL, name TEXT NOT NULL, payload TEXT NOT NULL, err TEXT NOT NULL, failed_at INTEGER NOT NULL)')!
	return DbQueue{
		orm:      orm
		registry: registry
	}
}

// dispatch_json stores a JSON-serializable payload (delay/retries configurable).
pub fn (mut q DbQueue) dispatch_json[T](queue string, name string, payload T, delay_seconds int, max_attempts int) !i64 {
	return q.dispatch(queue, name, json2.encode(payload, json2.EncoderOptions{}), delay_seconds,
		max_attempts)
}

// dispatch stores a raw payload for `name` on `queue`.
pub fn (mut q DbQueue) dispatch(queue string, name string, payload string, delay_seconds int, max_attempts int) !i64 {
	now := time.now().unix()
	avail := now + i64(delay_seconds)
	mut max_a := max_attempts
	if max_a <= 0 {
		max_a = 5
	}
	q.orm.exec_raw('INSERT INTO jobs (queue, name, payload, available_at, attempts, max_attempts, created_at) VALUES (${quote_ident(queue)}, ${quote_ident(name)}, ${quote_ident(payload)}, ${avail}, 0, ${max_a}, ${now})')!
	rows := q.orm.db.exec('SELECT last_insert_rowid()') or {
		return error('db queue: cannot read rowid')
	}
	if rows.len == 0 || rows[0].vals.len == 0 {
		return error('db queue: cannot read rowid')
	}
	return rows[0].vals[0].i64()
}

// queue_size counts pending (reserved or not) jobs on queue.
pub fn (mut q DbQueue) queue_size(queue string) int {
	rows := q.orm.db.exec('SELECT count(*) FROM jobs WHERE queue = ${quote_ident(queue)}') or {
		return 0
	}
	if rows.len == 0 || rows[0].vals.len == 0 {
		return 0
	}
	return rows[0].vals[0].int()
}

// failed_count counts dead-lettered jobs.
pub fn (mut q DbQueue) failed_count() int {
	rows := q.orm.db.exec('SELECT count(*) FROM failed_jobs') or { return 0 }
	if rows.len == 0 || rows[0].vals.len == 0 {
		return 0
	}
	return rows[0].vals[0].int()
}

// reclaim_stuck releases reservations older than `stuck_seconds` (crashed
// workers) back to pending. Call periodically (scheduler) per queue.
pub fn (mut q DbQueue) reclaim_stuck(queue string, stuck_seconds int) int {
	cutoff := time.now().unix() - i64(stuck_seconds)
	q.orm.exec_raw('UPDATE jobs SET reserved_at = 0, reserved_by = "" WHERE queue = ${quote_ident(queue)} AND reserved_at > 0 AND reserved_at < ${cutoff}') or {
		return 0
	}
	rows := q.orm.db.exec('SELECT changes()') or { return 0 }
	if rows.len == 0 || rows[0].vals.len == 0 {
		return 0
	}
	return rows[0].vals[0].int()
}

// backoff_for maps a 1-based failure count to a delay in seconds.
pub fn backoff_for(failures int) i64 {
	if failures <= 0 {
		return 0
	}
	mut d := i64(30)
	for _ in 1 .. failures {
		d *= 2
		if d > 3600 {
			return 3600
		}
	}
	return d
}

struct ClaimedJob {
	id           i64
	name         string
	payload      string
	attempts     int
	max_attempts int
	created_at   i64
}

// work_once reserves and runs ONE due job. Returns false when the queue is
// empty. Handler errors retry with backoff until `max_attempts`, then move
// to `failed_jobs`. Unknown job names dead-letter immediately.
pub fn (mut q DbQueue) work_once(queue string, worker string, mut app Application) !bool {
	now := time.now().unix()
	// Atomic claim inside a transaction: only one worker wins the row.
	q.orm.begin()!
	rows := q.orm.db.exec('SELECT id, name, payload, attempts, max_attempts, created_at FROM jobs WHERE queue = ${quote_ident(queue)} AND available_at <= ${now} AND reserved_at = 0 ORDER BY id LIMIT 1') or {
		q.orm.rollback() or {}
		return err
	}
	if rows.len == 0 || rows[0].vals.len < 5 {
		q.orm.rollback() or {}
		return false
	}
	vals := rows[0].vals
	job := ClaimedJob{vals[0].i64(), vals[1], vals[2], vals[3].int(), vals[4].int(), vals[5].i64()}
	q.orm.exec_raw('UPDATE jobs SET reserved_at = ${now}, reserved_by = ${quote_ident(worker)} WHERE id = ${job.id} AND reserved_at = 0') or {
		q.orm.rollback() or {}
		return err
	}
	changed := q.orm.db.exec('SELECT changes()') or {
		q.orm.rollback() or {}
		return err
	}
	if changed.len == 0 || changed[0].vals.len == 0 || changed[0].vals[0].int() == 0 {
		// Lost the race: another worker claimed it first.
		q.orm.rollback() or {}
		return true
	}
	q.orm.commit()!

	info := JobInfo{
		queue:         queue
		name:          job.name
		payload:       job.payload
		id:            job.id.str()
		attempts:      job.attempts
		dispatched_at: job.created_at * 1000
	}
	middleware := q.registry.middleware_for(job.name)
	verdict := run_before_middleware(middleware, info, mut app) or {
		// A middleware bug must not silently drop the job: hold it and
		// surface the error.
		q.release_job(job.id, 10) or {}
		return err
	}
	if verdict.kind == .release {
		q.release_job(job.id, verdict.delay_seconds)!
		return true
	}
	handler := q.registry.handlers[job.name] or {
		// Unknown job: poison. Dead-letter without retry.
		q.dead_letter(queue, job.name, job.payload, 'db queue: no handler for `${job.name}`') or {}
		q.delete_job(job.id) or {}
		dispatch_job_failed(mut app, JobFailed{
			queue:   queue
			name:    job.name
			payload: job.payload
			id:      job.id.str()
			err:     'db queue: no handler for `${job.name}`'
		})
		return true
	}
	handler(job.payload, mut app) or {
		if err is JobRelease {
			q.release_job(job.id, err.delay_seconds)!
			run_after_middleware(middleware, info, JobOutcome{ kind: .released, probe: verdict.probe }, mut app)
			return true
		}
		run_after_middleware(middleware, info, JobOutcome{ kind: .failure, err: err, probe: verdict.probe }, mut app)
		dead := q.handle_failure(queue, job, err.msg()) or { false }
		if dead {
			dispatch_job_failed(mut app, JobFailed{
				queue:   queue
				name:    job.name
				payload: job.payload
				id:      job.id.str()
				err:     err.msg()
			})
		}
		return true
	}
	q.delete_job(job.id)!
	run_after_middleware(middleware, info, JobOutcome{ kind: .success, probe: verdict.probe }, mut app)
	return true
}

// release_job re-schedules a claimed job without counting an attempt, the way
// Laravel's $job->release() does. It keeps the row (and its id).
fn (mut q DbQueue) release_job(id i64, delay_seconds int) ! {
	delay := if delay_seconds > 0 { delay_seconds } else { 0 }
	avail := time.now().unix() + i64(delay)
	q.orm.exec_raw('UPDATE jobs SET available_at = ${avail}, reserved_at = 0, reserved_by = "" WHERE id = ${id}')!
}

// handle_failure retries with backoff or dead-letters past the limit. It
// reports whether the job was dead-lettered.
fn (mut q DbQueue) handle_failure(queue string, job ClaimedJob, errmsg string) !bool {
	next := job.attempts + 1
	if next >= job.max_attempts {
		q.dead_letter(queue, job.name, job.payload, errmsg)!
		q.delete_job(job.id)!
		return true
	}
	avail := time.now().unix() + backoff_for(next)
	q.orm.exec_raw('UPDATE jobs SET attempts = ${next}, available_at = ${avail}, reserved_at = 0, reserved_by = "" WHERE id = ${job.id}')!
	return false
}

fn (mut q DbQueue) dead_letter(queue string, name string, payload string, errmsg string) ! {
	now := time.now().unix()
	q.orm.exec_raw('INSERT INTO failed_jobs (queue, name, payload, err, failed_at) VALUES (${quote_ident(queue)}, ${quote_ident(name)}, ${quote_ident(payload)}, ${quote_ident(errmsg)}, ${now})')!
}

fn (mut q DbQueue) delete_job(id i64) ! {
	q.orm.exec_raw('DELETE FROM jobs WHERE id = ${id}')!
}

// work runs up to `limit` jobs (0 = unbounded) and returns the count.
pub fn (mut q DbQueue) work(queue string, worker string, mut app Application, limit int) !int {
	mut n := 0
	for {
		if limit > 0 && n >= limit {
			break
		}
		more := q.work_once(queue, worker, mut app)!
		if !more {
			break
		}
		n++
	}
	return n
}
