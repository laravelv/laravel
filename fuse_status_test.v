module laravel

import os
import time
import veb
import x.json2

fn fuse_status_test_app(store FuseStore) &Application {
	mut app := new_application()
	app.bind[Events](new_events())
	app.bind[Config](default_config())
	mut cfg := default_fuse_config()
	cfg.status_page.enabled = true
	cfg.services['demo'] = ServiceConfig{
		threshold:    50
		min_requests: 1
	}
	mut f := new_fuse(cfg, store) or { panic(err) }
	f.events = LaravelFuseEvents{
		app:    app
		events: app.make[Events]()
	}
	app.bind[Fuse](f)
	return app
}

fn test_status_page_serves_html_and_data() {
	mut app := fuse_status_test_app(new_memory_store())
	mut r := app.mut_router()
	register_fuse_status_routes(mut app, mut r)

	page := test_request(app, 'GET', '/fuse', '') or { panic(err) }
	assert page.res.status_code == 200
	assert page.res.body.contains('Fuse')

	data := test_request(app, 'GET', '/fuse/data', '') or { panic(err) }
	assert data.res.status_code == 200
	assert data.res.body.contains('"demo"')
	assert data.res.body.contains('circuit_breaker_enabled')
}

fn test_status_page_tracks_history() {
	mut app := fuse_status_test_app(new_memory_store())
	mut r := app.mut_router()
	register_fuse_status_routes(mut app, mut r)
	test_request(app, 'GET', '/fuse/data', '') or { panic(err) }
	app.make[Fuse]().breaker('demo').force_open() or { panic(err) }
	data := test_request(app, 'GET', '/fuse/data', '') or { panic(err) }
	assert data.res.body.contains('"from":"closed"')
	assert data.res.body.contains('"to":"open"')
}

fn test_status_page_forbidden_outside_local() {
	mut app := fuse_status_test_app(new_memory_store())
	mut cfg := app.make[Config]()
	cfg.set('app.env', 'production')
	mut r := app.mut_router()
	register_fuse_status_routes(mut app, mut r)
	page := test_request(app, 'GET', '/fuse', '') or { panic(err) }
	assert page.res.status_code == 403
	data := test_request(app, 'GET', '/fuse/data', '') or { panic(err) }
	assert data.res.status_code == 403
}

struct BrokenStore {}

fn (s BrokenStore) get(key string) ?string {
	_ = key
	return none
}

fn (s BrokenStore) put(key string, value string, ttl_seconds int) ! {
	_ = key
	_ = value
	_ = ttl_seconds
	return error('store down')
}

fn (s BrokenStore) forget(key string) ! {
	_ = key
	return error('store down')
}

fn (s BrokenStore) add(key string, value string, ttl_seconds int) !bool {
	_ = key
	_ = value
	_ = ttl_seconds
	return error('store down')
}

fn (s BrokenStore) increment(key string) !i64 {
	_ = key
	return error('store down')
}

fn (s BrokenStore) touch(key string, ttl_seconds int) ! {
	_ = key
	_ = ttl_seconds
	return error('store down')
}

fn (s BrokenStore) acquire_lock(key string, ttl_seconds int) !bool {
	_ = key
	_ = ttl_seconds
	return error('store down')
}

fn (s BrokenStore) release_lock(key string) ! {
	_ = key
	return error('store down')
}

fn test_status_rows_json() {
	app := fuse_status_test_app(new_memory_store())
	f := app.make[Fuse]()
	f.breaker('demo').force_open() or { panic(err) }
	rows := fuse_rows(f, ['demo'])
	assert rows.len == 1
	assert rows[0].state == 'open'
	raw := json2.encode(rows, json2.EncoderOptions{})
	assert raw.contains('"state":"open"')
	assert raw.contains('"service":"demo"')
}

fn pass_middleware(mut ctx Context) (bool, veb.Result) {
	_ = ctx
	return true, veb.no_result()
}

fn test_status_routes_with_middleware() {
	mut app := fuse_status_test_app(new_memory_store())
	mut r := app.mut_router()
	r.register_middleware('pass', pass_middleware)
	register_fuse_status_routes_with(mut app, mut r, ['pass'])
	page := test_request(app, 'GET', '/fuse', '') or { panic(err) }
	assert page.res.status_code == 200
}

fn test_file_fuse_store() {
	dir := os.join_path(os.temp_dir(), 'fuse_file_store_${time.now().unix()}')
	store := new_file_fuse_store(new_file_cache(dir))
	store.put('k', 'v1', 60)!
	assert (store.get('k') or { '' }) == 'v1'
	assert !store.add('k', 'v2', 60)!
	assert store.add('fresh', 'x', 60)!
	assert store.increment('counter')! == 1
	assert store.increment('counter')! == 2
	store.touch('counter', 60)!
	assert store.acquire_lock('lock', 60)!
	assert !store.acquire_lock('lock', 60)!
	store.release_lock('lock')!
	assert store.acquire_lock('lock', 60)!
	os.rmdir_all(dir) or {}
}

fn test_status_data_503_when_store_fails() {
	mut app := fuse_status_test_app(BrokenStore{})
	mut r := app.mut_router()
	register_fuse_status_routes(mut app, mut r)
	data := test_request(app, 'GET', '/fuse/data', '') or { panic(err) }
	assert data.res.status_code == 503
	assert data.res.body.contains('unavailable')
}
