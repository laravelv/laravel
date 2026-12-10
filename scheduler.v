module laravel

import time

// ScheduledTask is one cron-like entry. Either `interval_seconds` elapses
// since the last run, a cron expression matches the current minute, or the
// task runs on demand via `run_due(force: true)`.
pub struct ScheduledTask {
pub:
	name             string
	interval_seconds int
	cron             string
mut:
	last_run i64
	task     fn (mut Application) = unsafe { nil }
}

// Scheduler holds fluent, cron-like background tasks.
pub struct Scheduler {
mut:
	tasks           []ScheduledTask
	tz_offset_hours int
}

// new_scheduler creates an empty scheduler.
pub fn new_scheduler() Scheduler {
	return Scheduler{}
}

// call registers a closure task with an interval in seconds.
pub fn (mut s Scheduler) call(name string, interval_seconds int, task fn (mut Application)) {
	s.tasks << ScheduledTask{
		name:             name
		interval_seconds: interval_seconds
		task:             task
	}
}

// cron registers a 5-field cron task (`min hour dom month dow`, UTC unless
// `in_timezone` shifted the scheduler). Supported atoms: `*`, `*/n`,
// `a,b`, `a-b`, `a-b/n` with normal ranges (0-59 0-23 1-31 1-12 0-6
// Sunday=0). Invalid expressions are rejected.
pub fn (mut s Scheduler) cron(name string, expr string, task fn (mut Application)) ! {
	if !cron_valid(expr) {
		return error('scheduler: invalid cron expression `${expr}`')
	}
	s.tasks << ScheduledTask{
		name: name
		cron: expr
		task: task
	}
}

// in_timezone shifts wall-clock matching by `offset_hours` (e.g. +2 for
// CEST in winter-agnostic deployments; prefer one deployment per region
// over DST-aware math here — documented limitation).
pub fn (mut s Scheduler) in_timezone(offset_hours int) {
	s.tz_offset_hours = offset_hours
}

// every_minute registers a 60s task.
pub fn (mut s Scheduler) every_minute(name string, task fn (mut Application)) {
	s.call(name, 60, task)
}

// hourly registers a 3600s task.
pub fn (mut s Scheduler) hourly(name string, task fn (mut Application)) {
	s.call(name, 3600, task)
}

// daily registers a 86400s task.
pub fn (mut s Scheduler) daily(name string, task fn (mut Application)) {
	s.call(name, 86400, task)
}

// names returns sorted task names.
pub fn (s Scheduler) names() []string {
	mut out := []string{}
	for t in s.tasks {
		out << t.name
	}
	out.sort()
	return out
}

// run_due executes every task whose interval elapsed, whose cron matches
// the current minute, or all when forced. Returns the names that ran.
pub fn (mut s Scheduler) run_due(mut app Application, force bool) []string {
	now := time.now().unix()
	mut ran := []string{}
	t := time.now().add_seconds(s.tz_offset_hours * 3600)
	// V `day_of_week`: Sunday=1 .. Saturday=7; cron uses Sunday=0..6.
	vdow := t.day_of_week()
	dow := if vdow == 1 { 0 } else { vdow - 1 }
	for mut task in s.tasks {
		mut due := force || now - task.last_run >= task.interval_seconds
		if task.cron != '' {
			due = force || (cron_matches(task.cron, t.minute, t.hour, t.day, int(t.month), dow)
				&& now - task.last_run >= 60)
		}
		if due {
			task.task(mut app)
			task.last_run = now
			ran << task.name
		}
	}
	return ran
}

// run_due_locked runs due tasks only while `acquire` holds (distributed
// overlap prevention): acquire once per sweep, release afterwards. Back it
// with `RedisLock.acquire/release` in multi-instance deployments or a stub
// returning true in tests/single-process.
pub fn (mut s Scheduler) run_due_locked(mut app Application, force bool, acquire fn () bool, release fn ()) []string {
	if !acquire() {
		return []string{}
	}
	ran := s.run_due(mut app, force)
	release()
	return ran
}

// cron_valid reports whether expr parses as 5 cron fields.
pub fn cron_valid(expr string) bool {
	parts := expr.split(' ')
	if parts.len != 5 {
		return false
	}
	limits := [[0, 59], [0, 23], [1, 31], [1, 12], [0, 6]]
	for i, p in parts {
		if !cron_field_ok(p, limits[i][0], limits[i][1]) {
			return false
		}
	}
	return true
}

// cron_matches tests one minute against expr (dow 7 == Sunday).
pub fn cron_matches(expr string, minute int, hour int, dom int, month int, dow int) bool {
	parts := expr.split(' ')
	if parts.len != 5 {
		return false
	}
	values := [minute, hour, dom, month, if dow == 7 { 0 } else { dow }]
	limits := [[0, 59], [0, 23], [1, 31], [1, 12], [0, 6]]
	for i, p in parts {
		// Cron accepts 7 as Sunday; the clock reports Sunday as 0.
		field := if i == 4 && p == '7' { '0' } else { p }
		if !cron_value_ok(field, values[i], limits[i][0], limits[i][1]) {
			return false
		}
	}
	return true
}

fn cron_field_ok(field string, lo int, hi int) bool {
	for atom in field.split(',') {
		mut base := atom
		mut step := 1
		if atom.contains('/') {
			segs := atom.split('/')
			if segs.len != 2 {
				return false
			}
			base = segs[0]
			step = segs[1].int()
			if step <= 0 {
				return false
			}
		}
		if base == '' || base == '*' {
			continue
		}
		if base.contains('-') {
			segs := base.split('-')
			if segs.len != 2 {
				return false
			}
			a := segs[0].int()
			b := segs[1].int()
			if base != '${a}-${b}' || a < lo || b > hi || a > b {
				return false
			}
			continue
		}
		v := base.int()
		if base != v.str() || v < lo || v > hi {
			return false
		}
	}
	return true
}

fn cron_value_ok(field string, value int, lo int, hi int) bool {
	for atom in field.split(',') {
		mut base := atom
		mut step := 1
		if atom.contains('/') {
			segs := atom.split('/')
			if segs.len != 2 {
				continue
			}
			base = segs[0]
			step = segs[1].int()
			if step <= 0 {
				continue
			}
		}
		if base == '' || base == '*' {
			if (value - lo) % step == 0 {
				return true
			}
			continue
		}
		if base.contains('-') {
			segs := base.split('-')
			if segs.len != 2 {
				continue
			}
			a := segs[0].int()
			b := segs[1].int()
			if value >= a && value <= b && (value - a) % step == 0 {
				return true
			}
			continue
		}
		if base == value.str() {
			return true
		}
	}
	return false
}
