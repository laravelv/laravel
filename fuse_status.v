module laravel

import net.http
import time
import veb
import x.json2

// FuseTransition is one state change shown on the status page.
pub struct FuseTransition {
pub:
	from string
	to   string
	time string
}

// FuseServiceStatus is one service's status page entry.
pub struct FuseServiceStatus {
pub:
	state           string
	attempts        i64
	failures        i64
	failure_rate    f64
	opened_at       ?i64
	recovery_at     ?i64
	timeout         int
	threshold       int
	min_requests    int
	window          int
	probe_candidate ?HeldJob
	state_history   []FuseTransition
}

// FuseStatusData is the /fuse/data payload.
pub struct FuseStatusData {
pub:
	services                map[string]FuseServiceStatus
	circuit_breaker_enabled bool
	timestamp               string
}

const fuse_history_ttl = 24 * 60 * 60

fn fuse_safe_prefix(prefix string) string {
	mut out := ''
	for ch in prefix {
		keep := (ch >= `a` && ch <= `z`) || (ch >= `A` && ch <= `Z`) || (ch >= `0` && ch <= `9`)
			|| ch == `/` || ch == `-` || ch == `_`
		if keep {
			out += ch.ascii_str()
		}
	}
	return out.trim('/')
}

fn fuse_status_allowed(ctx &Context) bool {
	f := ctx.app.make[Fuse]()
	if f.cfg.status_page.allow_remote {
		return true
	}
	return ctx.config().get('app.env', 'local') == 'local'
}

fn fuse_track_history(store FuseStore, prefix string, service string, state CircuitState) ![]FuseTransition {
	last_key := '${prefix}:status:last_state:${service}'
	history_key := '${prefix}:status:history:${service}'
	last := store.get(last_key) or { '' }
	mut history := []FuseTransition{}
	if raw := store.get(history_key) {
		history = json2.decode[[]FuseTransition](raw, json2.DecoderOptions{}) or {
			[]FuseTransition{}
		}
	}
	if last != '' && last != state.label() {
		history << FuseTransition{
			from: last
			to:   state.label()
			time: time.now().hhmmss()
		}
		if history.len > 20 {
			history = history[history.len - 20..]
		}
		store.put(history_key, json2.encode(history, json2.EncoderOptions{}), fuse_history_ttl)!
	}
	store.put(last_key, state.label(), fuse_history_ttl)!
	return history
}

// register_fuse_status_routes adds GET /<prefix> and GET /<prefix>/data.
pub fn register_fuse_status_routes(mut app Application, mut r Router) {
	register_fuse_status_routes_with(mut app, mut r, []string{})
}

// register_fuse_status_routes_with is register_fuse_status_routes with extra
// route middleware names. Set status_page.allow_remote when auth middleware
// replaces the default local-only guard.
pub fn register_fuse_status_routes_with(mut app Application, mut r Router, middleware []string) {
	f := app.make[Fuse]()
	if !f.cfg.status_page.enabled {
		return
	}
	prefix := fuse_safe_prefix(f.cfg.status_page.prefix)
	r.add('GET', '/${prefix}', fuse_status_page, middleware)
	r.add('GET', '/${prefix}/data', fuse_status_data, middleware)
}

// fuse_status_page serves the monitoring page.
pub fn fuse_status_page(mut ctx Context) veb.Result {
	if !fuse_status_allowed(ctx) {
		ctx.res.set_status(http.Status.forbidden)
		return ctx.text('Forbidden')
	}
	f := ctx.app.make[Fuse]()
	prefix := fuse_safe_prefix(f.cfg.status_page.prefix)
	interval := if f.cfg.status_page.polling_interval > 0 {
		f.cfg.status_page.polling_interval
	} else {
		2
	}
	return ctx.html(fuse_status_html(prefix, interval))
}

// fuse_status_data serves the JSON the page polls. It answers 503 when the
// cache cannot be read.
pub fn fuse_status_data(mut ctx Context) veb.Result {
	if !fuse_status_allowed(ctx) {
		ctx.res.set_status(http.Status.forbidden)
		return ctx.text('Forbidden')
	}
	f := ctx.app.make[Fuse]()
	enabled := f.is_enabled() or { false }
	mut services := map[string]FuseServiceStatus{}
	for name in fuse_service_names(f) {
		breaker := f.breaker(name)
		breaker.is_open() or {
			ctx.res.set_status(http.Status.service_unavailable)
			return ctx.json({
				'message': 'Circuit data is unavailable.'
			})
		}
		stats := breaker.stats() or {
			ctx.res.set_status(http.Status.service_unavailable)
			return ctx.json({
				'message': 'Circuit data is unavailable.'
			})
		}
		history := fuse_track_history(f.store, f.cfg.cache_prefix, name, stats.state) or {
			ctx.res.set_status(http.Status.service_unavailable)
			return ctx.json({
				'message': 'Circuit data is unavailable.'
			})
		}
		services[name] = FuseServiceStatus{
			state:           stats.state.label()
			attempts:        stats.attempts
			failures:        stats.failures
			failure_rate:    stats.failure_rate
			opened_at:       stats.opened_at
			recovery_at:     stats.recovery_at
			timeout:         int(stats.timeout)
			threshold:       stats.threshold
			min_requests:    stats.min_requests
			window:          int(stats.window)
			probe_candidate: stats.probe_candidate
			state_history:   history
		}
	}
	return ctx.json(FuseStatusData{
		services:                services
		circuit_breaker_enabled: enabled
		timestamp:               time.now().hhmmss()
	})
}

fn fuse_status_html(prefix string, interval int) string {
	return '<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Fuse status</title>
<style>
body { font: 14px/1.5 system-ui, sans-serif; margin: 2rem; color: #111; }
table { border-collapse: collapse; width: 100%; }
th, td { border-bottom: 1px solid #ddd; padding: .4rem .6rem; text-align: left; }
th { background: #f5f5f5; }
#note { margin-bottom: 1rem; color: #555; }
</style>
</head>
<body>
<h1>Fuse</h1>
<div id="note">Loading…</div>
<table>
<thead><tr><th>Service</th><th>State</th><th>Rate</th><th>Attempts</th><th>Failures</th><th>Threshold</th><th>Timeout</th><th>Window</th><th>Probe</th></tr></thead>
<tbody id="rows"></tbody>
</table>
<script>
const interval = ' + interval.str() + ' * 1000;
function cell(row, text) {
  const td = document.createElement("td");
  td.textContent = text;
  row.appendChild(td);
}
async function refresh() {
  const rows = document.getElementById("rows");
  const note = document.getElementById("note");
  try {
    const res = await fetch("/' + prefix + '/data");
    if (!res.ok) { note.textContent = "Circuit data is unavailable."; return; }
    const data = await res.json();
    note.textContent = "Circuit breaker " + (data.circuit_breaker_enabled ? "enabled" : "disabled") + " - " + data.timestamp;
    rows.textContent = "";
    for (const name of Object.keys(data.services).sort()) {
      const s = data.services[name];
      const tr = document.createElement("tr");
      cell(tr, name); cell(tr, s.state); cell(tr, s.failure_rate + "%");
      cell(tr, String(s.attempts)); cell(tr, String(s.failures));
      cell(tr, s.threshold + "%"); cell(tr, s.timeout + "s"); cell(tr, s.window + "s");
      cell(tr, s.probe_candidate ? s.probe_candidate.id : "-");
      rows.appendChild(tr);
    }
  } catch (e) { note.textContent = "Circuit data is unavailable."; }
}
refresh();
setInterval(refresh, interval);
</script>
</body>
</html>'
}
