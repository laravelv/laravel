module laravel

import time

// Job is implemented by queued work.
pub interface Job {
	handle(mut app Application)
}

// Queue stores jobs in memory.
pub struct Queue {
pub mut:
	jobs       []Job
	middleware []JobMiddleware
}

pub fn new_queue() Queue {
	return Queue{}
}

pub fn (mut q Queue) push(job Job) {
	q.jobs << job
}

// use appends job middleware, run in order for every job.
pub fn (mut q Queue) use(middleware JobMiddleware) {
	q.middleware << middleware
}

// work runs the jobs. A job a middleware holds stays queued for the next
// work() call (the in-memory queue has no delay), so a held job is never lost
// and never livelocks the loop. Unlike the durable drivers, in-memory jobs
// cannot report errors, so an attempt is always a success.
pub fn (mut q Queue) work(mut app Application) {
	mut pending := []Job{}
	for job in q.jobs {
		info := JobInfo{
			queue:         'default'
			name:          typeof(job).name
			attempts:      0
			dispatched_at: time.now().unix_milli()
		}
		verdict := run_before_middleware(q.middleware, info, mut app) or { proceed() }
		if verdict.kind == .release {
			pending << job
			continue
		}
		job.handle(mut app)
		run_after_middleware(q.middleware, info, JobOutcome{ kind: .success }, mut app)
	}
	q.jobs = pending
}
