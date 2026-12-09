module laravel

import time

// FailedJob records a job that threw during work().
pub struct FailedJob {
pub:
	job_name  string
	err       string
	failed_at i64
}

// FailedJobStore keeps failed jobs in memory for inspection and retry.
pub struct FailedJobStore {
mut:
	items []FailedJob
}

// new_failed_job_store creates an empty failed-job store.
pub fn new_failed_job_store() FailedJobStore {
	return FailedJobStore{}
}

// record appends a failure.
pub fn (mut s FailedJobStore) record(job_name string, err string) {
	s.items << FailedJob{job_name, err, time.now().unix()}
}

// all returns a clone of every failure.
pub fn (s FailedJobStore) all() []FailedJob {
	return s.items.clone()
}

// count returns the number of recorded failures.
pub fn (s FailedJobStore) count() int {
	return s.items.len
}

// flush clears every failure.
pub fn (mut s FailedJobStore) flush() {
	s.items = []FailedJob{}
}

// JobBatch groups jobs to dispatch together and tracks completion.
pub struct JobBatch {
pub mut:
	name string
	jobs []Job
	done int
}

// new_job_batch creates a named empty batch.
pub fn new_job_batch(name string) JobBatch {
	return JobBatch{ name: name }
}

// add queues a job into the batch.
pub fn (mut b JobBatch) add(job Job) {
	b.jobs << job
}

// dispatch pushes every job into queue.
pub fn (b JobBatch) dispatch(mut queue Queue) {
	for job in b.jobs {
		queue.push(job)
	}
}

// work_all runs every job in-process and counts completions.
pub fn (mut b JobBatch) work_all(mut app Application) {
	for job in b.jobs {
		job.handle(mut app)
		b.done++
	}
	b.jobs = []Job{}
}

// JobChain runs jobs sequentially, stopping at the first V panic-free
// error boundary. Jobs that need fallible steps should record failures
// into FailedJobStore rather than panicking.
pub struct JobChain {
mut:
	jobs []Job
}

// new_job_chain creates an empty chain.
pub fn new_job_chain() JobChain {
	return JobChain{}
}

// then appends a job and returns the chain for fluent chaining.
pub fn (mut c JobChain) then(job Job) JobChain {
	c.jobs << job
	return c
}

// dispatch pushes jobs in order so workers preserve sequencing.
pub fn (c JobChain) dispatch(mut queue Queue) {
	for job in c.jobs {
		queue.push(job)
	}
}

// run executes jobs in order in-process.
pub fn (mut c JobChain) run(mut app Application) {
	for job in c.jobs {
		job.handle(mut app)
	}
	c.jobs = []Job{}
}

// RateLimiter allows `max_attempts` acquisitions per `window_seconds`
// using a Cache backend. Keys are typically `user:<id>` or `ip:<addr>`.
//
// SINGLE-PROCESS SCOPE: backed by the given `&Cache`, counters are not
// shared across processes or hosts. Use a Redis-backed counter for
// multi-instance login/endpoint throttling in production.
pub struct RateLimiter {
mut:
	cache &Cache
}

// new_rate_limiter wraps an existing Cache.
pub fn new_rate_limiter(mut cache Cache) RateLimiter {
	return RateLimiter{cache}
}

// hit records one attempt and returns true when under the limit.
pub fn (mut l RateLimiter) hit(key string, max_attempts int, window_seconds int) bool {
	ckey := 'ratelimit::' + key
	current := l.cache.get[int](ckey) or { 0 }
	if current >= max_attempts {
		return false
	}
	l.cache.put(ckey, '${current + 1}', window_seconds)
	return true
}

// remaining returns attempts left in the current window.
pub fn (l RateLimiter) remaining(key string, max_attempts int) int {
	current := l.cache.get[int]('ratelimit::' + key) or { 0 }
	rest := max_attempts - current
	if rest < 0 {
		return 0
	}
	return rest
}

// DatabaseQueueDescriptor describes a durable queue table. The executable
// jobs still live in the in-memory Queue; the descriptor table gives
// observability and crash recovery bookkeeping via SQLite.
pub struct DatabaseQueueDescriptor {
pub:
	table string = 'jobs'
}

// ensure_table creates the bookkeeping table when missing.
pub fn (d DatabaseQueueDescriptor) ensure_table(mut orm ORM) ! {
	orm.exec_raw('CREATE TABLE IF NOT EXISTS ${d.table} (id INTEGER PRIMARY KEY AUTOINCREMENT, queue TEXT NOT NULL, payload TEXT NOT NULL)')!
}

// record pushes a job description row for observability.
pub fn (d DatabaseQueueDescriptor) record(mut orm ORM, queue_name string, payload string) ! {
	safe_q := queue_name.replace("'", "''")
	safe_p := payload.replace("'", "''")
	orm.exec_raw("INSERT INTO ${d.table} (queue, payload) VALUES ('${safe_q}', '${safe_p}')")!
}
