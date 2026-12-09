module laravel

import x.json2

// FuseStatusRow is one service's status, in the CLI's JSON shape.
pub struct FuseStatusRow {
pub:
	service         string
	state           string
	attempts        i64
	failures        i64
	failure_rate    f64
	threshold       int
	timeout         int
	window          int
	min_requests    int
	opened_at       ?i64
	recovery_at     ?i64
	probe_candidate ?HeldJob
}

fn fuse_service_names(f &Fuse) []string {
	mut names := []string{}
	for name, _ in f.cfg.services {
		names << name
	}
	names.sort()
	return names
}

fn fuse_selected_services(f &Fuse, args []string) []string {
	mut requested := []string{}
	for arg in args {
		if !arg.starts_with('-') {
			requested << arg
		}
	}
	names := fuse_service_names(f)
	if requested.len == 0 {
		return names
	}
	mut out := []string{}
	for name in names {
		if name in requested {
			out << name
		}
	}
	for name in requested {
		if name !in names {
			eprintln('fuse: unknown service `${name}`')
		}
	}
	return out
}

fn fuse_rows(f &Fuse, names []string) []FuseStatusRow {
	mut rows := []FuseStatusRow{}
	for name in names {
		breaker := f.breaker(name)
		breaker.is_open() or {}
		stats := breaker.stats() or { continue }
		rows << FuseStatusRow{
			service:         name
			state:           stats.state.label()
			attempts:        stats.attempts
			failures:        stats.failures
			failure_rate:    stats.failure_rate
			threshold:       stats.threshold
			timeout:         int(stats.timeout)
			window:          int(stats.window)
			min_requests:    stats.min_requests
			opened_at:       stats.opened_at
			recovery_at:     stats.recovery_at
			probe_candidate: stats.probe_candidate
		}
	}
	return rows
}

// FuseStatusCommand prints every circuit's state.
pub struct FuseStatusCommand {}

// name implements ConsoleCommand.
pub fn (c FuseStatusCommand) name() string {
	return 'fuse:status'
}

// description implements ConsoleCommand.
pub fn (c FuseStatusCommand) description() string {
	return 'Show the state of Fuse circuit breakers.'
}

// handle implements ConsoleCommand.
pub fn (c FuseStatusCommand) handle(mut app Application, args []string) {
	f := app.make[Fuse]()
	rows := fuse_rows(f, fuse_selected_services(f, args))
	if '--json' in args {
		println(json2.encode(rows, json2.EncoderOptions{}))
		return
	}
	println('SERVICE\tSTATE\tRATE\tATTEMPTS\tFAILURES\tTHRESHOLD\tTIMEOUT\tWINDOW\tPROBE')
	for row in rows {
		probe := if job := row.probe_candidate { job.id } else { '-' }
		println('${row.service}\t${row.state}\t${row.failure_rate}%\t${row.attempts}\t${row.failures}\t${row.threshold}%\t${row.timeout}s\t${row.window}s\t${probe}')
	}
}

// FuseResetCommand clears circuits and their stats.
pub struct FuseResetCommand {}

// name implements ConsoleCommand.
pub fn (c FuseResetCommand) name() string {
	return 'fuse:reset'
}

// description implements ConsoleCommand.
pub fn (c FuseResetCommand) description() string {
	return 'Reset Fuse circuits to closed and clear their stats.'
}

// handle implements ConsoleCommand.
pub fn (c FuseResetCommand) handle(mut app Application, args []string) {
	f := app.make[Fuse]()
	for name in fuse_selected_services(f, args) {
		f.breaker(name).reset() or {
			eprintln('fuse: reset ${name}: ${err.msg()}')
			continue
		}
		println('reset ${name}')
	}
}

// FuseOpenCommand forces a circuit open.
pub struct FuseOpenCommand {}

// name implements ConsoleCommand.
pub fn (c FuseOpenCommand) name() string {
	return 'fuse:open'
}

// description implements ConsoleCommand.
pub fn (c FuseOpenCommand) description() string {
	return 'Force a Fuse circuit open: fuse:open <service>.'
}

// handle implements ConsoleCommand.
pub fn (c FuseOpenCommand) handle(mut app Application, args []string) {
	f := app.make[Fuse]()
	for name in fuse_selected_services(f, args) {
		changed := f.breaker(name).force_open() or {
			eprintln('fuse: open ${name}: ${err.msg()}')
			continue
		}
		println(if changed { 'opened ${name}' } else { '${name} was already open' })
	}
}

// FuseCloseCommand forces a circuit closed.
pub struct FuseCloseCommand {}

// name implements ConsoleCommand.
pub fn (c FuseCloseCommand) name() string {
	return 'fuse:close'
}

// description implements ConsoleCommand.
pub fn (c FuseCloseCommand) description() string {
	return 'Force a Fuse circuit closed: fuse:close <service>.'
}

// handle implements ConsoleCommand.
pub fn (c FuseCloseCommand) handle(mut app Application, args []string) {
	f := app.make[Fuse]()
	for name in fuse_selected_services(f, args) {
		changed := f.breaker(name).force_close() or {
			eprintln('fuse: close ${name}: ${err.msg()}')
			continue
		}
		println(if changed { 'closed ${name}' } else { '${name} was already closed' })
	}
}
