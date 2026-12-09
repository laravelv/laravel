module laravel

@[heap]
struct MwState {
mut:
	before_calls int
	release_next bool
	outcomes     []JobOutcome
}

fn (mut s MwState) record_before() bool {
	s.before_calls++
	release := s.release_next
	s.release_next = false
	return release
}

fn (mut s MwState) record_after(outcome JobOutcome) {
	s.outcomes << outcome
}

struct CountingMiddleware {
	state &MwState
}

fn (m CountingMiddleware) before(info JobInfo, mut app Application) !JobVerdict {
	_ = info
	_ = app
	if m.state.record_before() {
		return release(30)
	}
	return proceed()
}

fn (m CountingMiddleware) after(info JobInfo, outcome JobOutcome, mut app Application) {
	_ = info
	_ = app
	m.state.record_after(outcome)
}

fn counting(state &MwState) []JobMiddleware {
	mut out := []JobMiddleware{}
	out << CountingMiddleware{state}
	return out
}

fn middleware_ok_job(payload string, mut app Application) ! {
	mut c := app.make[Cache]()
	c.put('mw_job_ran', payload, 60)
}

fn middleware_fail_job(payload string, mut app Application) ! {
	_ = payload
	_ = app
	return error('boom')
}

fn middleware_self_release_job(payload string, mut app Application) ! {
	_ = payload
	_ = app
	return release_job(15)
}

fn test_db_queue_middleware_releases_without_counting_attempts() {
	mut orm := new_orm(':memory:') or { panic(err) }
	mut state := &MwState{}
	middleware := counting(state)
	mut reg := new_job_registry()
	reg.register_with_middleware('ok', middleware_ok_job, middleware)
	mut app := new_application()
	app.bind[Cache](new_cache())
	mut dq := new_db_queue(mut orm, reg) or { panic(err) }
	dq.dispatch('default', 'ok', 'hello', 0, 3) or { panic(err) }

	state.release_next = true
	dq.work_once('default', 'w1', mut app) or { panic(err) }
	assert state.before_calls == 1
	assert state.outcomes.len == 0, 'a held job must not run'
	assert dq.queue_size('default') == 1
	rows := orm.db.exec('SELECT attempts FROM jobs') or { panic(err) }
	assert rows[0].vals[0].int() == 0, 'release must not count an attempt'

	orm.exec_raw('UPDATE jobs SET available_at = 0') or { panic(err) }
	dq.work_once('default', 'w1', mut app) or { panic(err) }
	assert state.outcomes.len == 1
	assert state.outcomes[0].kind == .success
	assert dq.queue_size('default') == 0
	assert (app.make[Cache]().get[string]('mw_job_ran') or { '' }) == 'hello'
}

fn test_db_queue_middleware_sees_failure() {
	mut orm := new_orm(':memory:') or { panic(err) }
	state := &MwState{}
	middleware := counting(state)
	mut reg := new_job_registry()
	reg.register_with_middleware('fail', middleware_fail_job, middleware)
	mut app := new_application()
	mut dq := new_db_queue(mut orm, reg) or { panic(err) }
	dq.dispatch('default', 'fail', '{}', 0, 2) or { panic(err) }
	dq.work_once('default', 'w1', mut app) or { panic(err) }
	assert state.outcomes.len == 1
	assert state.outcomes[0].kind == .failure
	assert state.outcomes[0].err.msg() == 'boom'
}

fn test_db_queue_middleware_self_release() {
	mut orm := new_orm(':memory:') or { panic(err) }
	state := &MwState{}
	middleware := counting(state)
	mut reg := new_job_registry()
	reg.register_with_middleware('self', middleware_self_release_job, middleware)
	mut app := new_application()
	mut dq := new_db_queue(mut orm, reg) or { panic(err) }
	dq.dispatch('default', 'self', '{}', 0, 2) or { panic(err) }
	dq.work_once('default', 'w1', mut app) or { panic(err) }
	assert state.outcomes.len == 1
	assert state.outcomes[0].kind == .released
	assert dq.queue_size('default') == 1
	rows := orm.db.exec('SELECT attempts FROM jobs') or { panic(err) }
	assert rows[0].vals[0].int() == 0
}

@[heap]
struct MemoryJobState {
mut:
	runs int
}

fn (mut s MemoryJobState) run() {
	s.runs++
}

struct MemoryJob {
	state &MemoryJobState
}

fn (j MemoryJob) handle(mut app Application) {
	_ = app
	j.state.run()
}

fn test_memory_queue_holds_and_runs_later() {
	mut state := &MwState{}
	mut q := new_queue()
	q.use(CountingMiddleware{state})
	job_state := &MemoryJobState{}
	q.push(MemoryJob{job_state})
	state.release_next = true
	mut app := new_application()
	q.work(mut app)
	assert job_state.runs == 0
	assert q.jobs.len == 1, 'a held job stays queued'
	q.work(mut app)
	assert job_state.runs == 1
	assert q.jobs.len == 0
}
