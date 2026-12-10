module laravel

import os
import veb

// MiddlewareDef pairs a name with its function for explicit registration.
// Bootstrap lists middleware in `Options.middleware`; `base_app` registers
// each entry before routes run — mirroring Laravel Go's explicit middleware
// wiring in `bootstrap/app.go`. If a middleware needs a service, pass it
// explicitly when creating the value, never via container lookup.
pub struct MiddlewareDef {
pub:
	name string
	mw   MiddlewareFn
}

// Options is the explicit application configuration, mirroring Laravel Go's
// `bootstrap.Options()`. There are no globals: providers, middleware, and
// commands are listed here and consumed by `base_app` / `run`.
//
// NOTE (stock V 0.5.3): route files are deliberately NOT function values in
// this struct. Storing a cross-module `fn (mut r &Router, cfg &Config)` in a
// struct field (or passing it as a fn argument) and calling it crashes at
// runtime — only same-module locals and direct cross-module calls are safe.
// Route files therefore keep Go's plain-function shape
// (`pub fn web(mut r &Router, cfg &Config)`) and the application calls them
// DIRECTLY (see `bootstrap.boot()` in the skeleton). Same readability, zero
// indirection, no compiler trap.
//
// Middleware IS listed here: `MiddlewareDef` pairs a name with a
// `MiddlewareFn`, the exact shape the router already dispatches on stock
// 0.5.3 (see `Router.dispatch`). Only `fn (mut &T, ...)` values are affected
// by the indirect-call crash above — plain `MiddlewareFn` values in structs,
// slices, and maps are proven safe.
pub struct Options {
pub mut:
	providers  []ServiceProvider
	middleware []MiddlewareDef
	commands   []ConsoleCommand
}

// default_config builds the base configuration. Providers may bind their own
// `Config` first — `base_app` keeps an existing binding and only installs
// these defaults otherwise.
pub fn default_config() Config {
	mut c := new_config()
	c.load({
		'app.name': 'Laravel V'
		'app.env':  'local'
	})
	return c
}

// base_app composes the container: providers, boot, config. Route files are
// registered by the caller with direct calls (see note on `Options`), then
// `register_core` snapshots the router.
pub fn base_app(opts Options) &Application {
	mut app := new_application()
	for p in opts.providers {
		app.register_provider(p)
	}
	app.boot()
	if !app.has[Config]() {
		app.bind[Config](default_config())
	}
	mut r := app.mut_router()
	for m in opts.middleware {
		r.register_middleware(m.name, m.mw)
	}
	return app
}

// register_core registers the health route and snapshots the router into the
// container. HTTP boot, console boot, and tests all call it, so the three
// can never drift apart.
pub fn register_core(mut app Application, health string) {
	mut router := app.mut_router()
	router.get(health, health_check)
	app.bind[Router](*app.mut_router())
}

// run dispatches the console command named by the first CLI argument, or
// serves HTTP when there is none. The app arrives fully built (routes
// included) — see `bootstrap.boot()` in the skeleton:
//
// ```sh
// v run .               # serve on $PORT or 8080
// v run . serve 9000    # serve on 9000
// v run . migrate       # run the migrate command
// ```
pub fn run(app &Application, opts Options) {
	// NOTE: stock 0.5.3 miscompiles `mut` on `&Application` parameters in
	// this position (runtime crash in console dispatch), so the reference
	// is rebound to a mutable local first. Same constraint family as the
	// route-function values (see `bootstrap/app.v`).
	mut a := app
	mut console := new_console()
	for cmd in opts.commands {
		console.register(cmd)
	}
	args := if os.args.len > 1 { os.args[1..].clone() } else { []string{} }
	if args.len == 0 {
		serve_application(a, default_port())
		return
	}
	if args[0] == 'serve' {
		port := if args.len > 1 { args[1].int() } else { default_port() }
		serve_application(a, port)
		return
	}
	if console.has(args[0]) {
		rest := if args.len > 1 { args[1..].clone() } else { []string{} }
		console.run(mut a, args[0], rest) or { println(err.msg()) }
		return
	}
	println('unknown command `${args[0]}` (commands: serve ${console.names().join(' ')})')
}

pub fn health_check(mut ctx Context) veb.Result {
	return ctx.text('ok')
}

// not_found_handler is the declarative fallback for route files:
// `r.fallback(laravel.not_found_handler)` — no closure, no `veb` import.
pub fn not_found_handler(mut ctx Context) veb.Result {
	return ctx.not_found()
}

fn serve_application(app &Application, port int) {
	mut veb_app := new_app(app)
	veb.run_at[App, Context](mut veb_app, port: port) or { panic(err) }
}

fn default_port() int {
	p := os.getenv('PORT')
	if p != '' {
		return p.int()
	}
	return 8080
}
