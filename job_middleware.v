module laravel

// JobInfo identifies the attempt a job middleware sees. `id` and
// `dispatched_at` are empty/zero for the in-memory queue, which has no durable
// identity. `dispatched_at` is Unix milliseconds.
pub struct JobInfo {
pub:
	queue         string
	name          string
	payload       string
	id            string
	attempts      int
	dispatched_at i64
}

// JobOutcomeKind is how one attempt ended.
pub enum JobOutcomeKind {
	success
	failure
	released
	deleted
}

// JobOutcome is what a middleware learns after an attempt. `probe` echoes the
// verdict, so a breaker knows whether to record a probe or a normal attempt.
pub struct JobOutcome {
pub:
	kind  JobOutcomeKind
	err   IError = Error{}
	probe bool
}

// JobVerdictKind is a middleware's decision before an attempt.
pub enum JobVerdictKind {
	proceed
	release
}

// JobVerdict decides whether an attempt runs now or goes back to the queue.
// `probe` marks an attempt admitted as a recovery probe.
pub struct JobVerdict {
pub:
	kind          JobVerdictKind = .proceed
	delay_seconds int
	probe         bool
}

// proceed lets the attempt run.
pub fn proceed() JobVerdict {
	return JobVerdict{}
}

// release holds the attempt for delay_seconds without counting an error.
pub fn release(delay_seconds int) JobVerdict {
	return JobVerdict{
		kind:          .release
		delay_seconds: delay_seconds
	}
}

// JobMiddleware runs around a queue attempt. `before` may hold the job (for
// example while a circuit is open); `after` observes the outcome. Unlike
// Laravel's callback middleware, this contract passes no function values:
// stock V miscompiles cross-module function values in arguments.
pub interface JobMiddleware {
	before(info JobInfo, mut app Application) !JobVerdict
	after(info JobInfo, outcome JobOutcome, mut app Application)
}

// JobRelease is returned by a handler that wants to release itself instead of
// failing. The queue re-schedules it without counting an attempt.
pub struct JobRelease {
pub:
	delay_seconds int
}

// msg implements IError.
pub fn (e JobRelease) msg() string {
	return 'job released for ${e.delay_seconds}s'
}

// code implements IError.
pub fn (e JobRelease) code() int {
	return 0
}

// release_job builds a self-release error for a handler.
pub fn release_job(delay_seconds int) JobRelease {
	return JobRelease{delay_seconds}
}

// JobFailed reports a job that will not come back (dead-lettered).
pub struct JobFailed {
pub:
	queue   string
	name    string
	payload string
	id      string
	err     string
}

// run_before_middleware applies middleware in order and stops at the first
// release verdict.
pub fn run_before_middleware(middleware []JobMiddleware, info JobInfo, mut app Application) !JobVerdict {
	for m in middleware {
		verdict := m.before(info, mut app)!
		if verdict.kind == .release {
			return verdict
		}
	}
	return proceed()
}

// run_after_middleware notifies every middleware of the outcome.
pub fn run_after_middleware(middleware []JobMiddleware, info JobInfo, outcome JobOutcome, mut app Application) {
	for m in middleware {
		m.after(info, outcome, mut app)
	}
}

// dispatch_job_failed emits JobFailed when the application has an Events
// service, so probe-candidate cleanup never fails a queue.
pub fn dispatch_job_failed(mut app Application, event JobFailed) {
	if app.has[Events]() {
		app.make[Events]().dispatch(app, event)
	}
}
