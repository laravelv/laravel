module laravel

import os
import veb
import x.json2

// P1/P2 service tests: cron, distributed scheduler runs, DB notifications,
// Inertia protocol, templates, API envelopes, DSN builders, workflow CAS.

fn sched_probe(mut app Application) {
	mut c := app.make[Cache]()
	c.put('sched_ran', 'yes', 60)
}

fn test_cron_matching() {
	assert cron_valid('* * * * *')
	assert cron_valid('*/15 9-17 * * 1-5')
	assert cron_valid('0 0 1 1 0')
	assert !cron_valid('* * * *')
	assert !cron_valid('60 * * * *')
	assert !cron_valid('*/0 * * * *')
	assert !cron_valid('a b c d e')
	assert cron_matches('* * * * *', 3, 4, 5, 6, 2)
	assert cron_matches('0 9 * * 1', 0, 9, 15, 4, 1)
	assert !cron_matches('0 9 * * 1', 1, 9, 15, 4, 1)
	assert cron_matches('*/15 * * * *', 30, 0, 1, 1, 0)
	assert !cron_matches('*/15 * * * *', 31, 0, 1, 1, 0)
	assert cron_matches('0 0 * * 0', 0, 0, 4, 8, 0)
	assert cron_matches('0 0 * * 7', 0, 0, 4, 8, 0)
	assert !cron_matches('0 0 * * 0', 0, 0, 4, 8, 3)
}

fn test_scheduler_cron_and_locked() {
	mut app := new_application()
	app.bind[Cache](new_cache())
	mut sched := new_scheduler()
	sched.every_minute('fast', sched_probe)
	sched.cron('never', '0 0 29 2 3', sched_probe) or { panic(err) }
	mut bad := false
	sched.cron('bad', 'nope', sched_probe) or { bad = true }
	assert bad
	assert sched.names() == ['fast', 'never']
	// Locked run with a stub lock: executes.
	ran := sched.run_due_locked(mut app, true, fn () bool {
		return true
	}, fn () {})
	assert ran.len == 2
	assert (app.make[Cache]().get[string]('sched_ran') or { '' }) == 'yes'
	// Denied lock: nothing runs.
	ran2 := sched.run_due_locked(mut app, false, fn () bool {
		return false
	}, fn () {})
	assert ran2.len == 0
}

fn test_db_notifications() {
	mut orm := new_orm(':memory:') or { panic(err) }
	mut store := new_db_notification_store(mut orm) or { panic(err) }
	store.send('amina', 'welcome', 'hi') or { panic(err) }
	store.send('amina', 'task', 'due') or { panic(err) }
	store.send('bilal', 'welcome', 'hi') or { panic(err) }
	assert store.unread_count('amina') == 2
	assert store.for_user('amina', 0).len == 2
	assert store.for_user('bilal', 0).len == 1
	newest := store.for_user('amina', 1)
	assert newest.len == 1
	assert newest[0].kind == 'task'
	store.mark_read_id(newest[0].id, 'amina') or { panic(err) }
	assert store.unread_count('amina') == 1
	store.mark_read('amina') or { panic(err) }
	assert store.unread_count('amina') == 0
}

fn inertia_probe_page(url string) InertiaPage {
	return inertia_page('Probe', {
		'a': json2.Any('1')
		'b': json2.Any(2)
	}, url).with_version('v9')
}

fn test_inertia_protocol() {
	mut app := new_application()
	mut r := app.mut_router()
	r.get('/probe', fn (mut ctx Context) veb.Result {
		return inertia_render(mut ctx, inertia_probe_page(ctx.req.url))
	})
	r.post('/go', fn (mut ctx Context) veb.Result {
		return inertia_redirect(mut ctx, '/probe')
	})
	r.post('/out', fn (mut ctx Context) veb.Result {
		return inertia_location(mut ctx, 'https://example.com/x')
	})
	// JSON navigation.
	nav := test_request_with_headers(app, 'GET', '/probe', '', {
		'X-Inertia':         'true'
		'X-Inertia-Version': 'v9'
	}) or { panic(err) }
	assert nav.res.status_code == 200
	assert (nav.res.header.get_custom('X-Inertia') or { '' }) == 'true'
	assert nav.res.body.contains('"component":"Probe"')
	assert nav.res.body.contains('"version":"v9"')
	// Version mismatch.
	stale := test_request_with_headers(app, 'GET', '/probe', '', {
		'X-Inertia':         'true'
		'X-Inertia-Version': 'v8'
	}) or { panic(err) }
	assert stale.res.status_code == 409
	assert (stale.res.header.get_custom('X-Inertia-Location') or { '' }) == '/probe'
	// First visit HTML.
	doc := test_request(app, 'GET', '/probe', '') or { panic(err) }
	assert doc.res.body.contains('data-page')
	// Partial reload.
	part := test_request_with_headers(app, 'GET', '/probe', '', {
		'X-Inertia':                   'true'
		'X-Inertia-Version':           'v9'
		'X-Inertia-Partial-Data':      'a'
		'X-Inertia-Partial-Component': 'Probe'
	}) or { panic(err) }
	assert part.res.body.contains('"a":"1"')
	assert !part.res.body.contains('"b":2')
	// POST redirect is 303.
	redir := test_request_with_headers(app, 'POST', '/go', '', {
		'X-Inertia': 'true'
	}) or { panic(err) }
	assert redir.res.status_code == 303
	// External location is 409 + header.
	ext := test_request_with_headers(app, 'POST', '/out', '', {
		'X-Inertia': 'true'
	}) or { panic(err) }
	assert ext.res.status_code == 409
	assert (ext.res.header.get_custom('X-Inertia-Location') or { '' }) == 'https://example.com/x'
	// 422 shape.
	bad := test_request(app, 'POST', '/go', '') or { panic(err) }
	_ = bad
}

fn test_templates() {
	os.mkdir_all('resources/views') or { panic(err) }
	os.write_file('resources/views/tpl_row.html', '<li>{{name}}:{{n}}</li>') or { panic(err) }
	os.write_file('resources/views/tpl_layout.html', '<html>{{title}}|{{content}}</html>') or {
		panic(err)
	}
	os.write_file('resources/views/tpl_cond.html', '{{#if show}}hi {{name}}{{/if}}bye') or {
		panic(err)
	}
	v := new_view()
	assert v.render_partial('tpl_row.html', {
		'name': 'a'
		'n':    '1'
	}) == '<li>a:1</li>'
	rows := v.render_each('tpl_row.html', [{
		'name': 'a'
		'n':    '1'
	}, {
		'name': '<b>'
		'n':    '2'
	}])
	assert rows == '<li>a:1</li><li>&lt;b&gt;:2</li>'
	laid := v.render_layout('tpl_layout.html', '<p>x</p>', {
		'title': '<t>'
	})
	assert laid == '<html>&lt;t&gt;|<p>x</p></html>'
	assert v.render_conditional('tpl_cond.html', {
		'show': '1'
		'name': 'bo'
	}) == 'hi bobye'
	assert v.render_conditional('tpl_cond.html', {
		'show': ''
		'name': 'bo'
	}) == 'bye'
	os.rm('resources/views/tpl_row.html') or {}
	os.rm('resources/views/tpl_layout.html') or {}
	os.rm('resources/views/tpl_cond.html') or {}
}

fn test_api_envelopes() {
	mut app := new_application()
	mut r := app.mut_router()
	r.get('/ok', fn (mut ctx Context) veb.Result {
		return api_data(mut ctx, {
			'id': json2.Any(7)
		})
	})
	r.get('/paged', fn (mut ctx Context) veb.Result {
		return api_paged[string](mut ctx, ['a', 'b'], 2, 2, 3)
	})
	r.get('/boom', fn (mut ctx Context) veb.Result {
		return api_validation_failed(mut ctx, {
			'email': 'must be valid'
		})
	})
	r.get('/gone', fn (mut ctx Context) veb.Result {
		return api_not_found(mut ctx, 'missing')
	})
	ok := test_request(app, 'GET', '/ok', '') or { panic(err) }
	assert ok.res.status_code == 200
	assert ok.res.body.contains('"id":7')
	pg := test_request(app, 'GET', '/paged', '') or { panic(err) }
	assert pg.res.body.contains('"page":2')
	assert pg.res.body.contains('"total_pages":2')
	bad := test_request(app, 'GET', '/boom', '') or { panic(err) }
	assert bad.res.status_code == 422
	assert bad.res.body.contains('must be valid')
	gone := test_request(app, 'GET', '/gone', '') or { panic(err) }
	assert gone.res.status_code == 404
	parsed := validation_errors('validation: email must be a valid email')
	assert parsed['email'] == 'must be a valid email'
}

fn test_dsn_builders() {
	pg := postgres_from_env()
	assert pg.dsn().contains('host=127.0.0.1')
	assert pg.dsn().contains('sslmode=prefer')
	pg.validate() or { panic(err) }
	mut bad_pg := PostgresConfig{
		host:    ''
		port:    5432
		sslmode: 'prefer'
	}
	mut failed := false
	bad_pg.validate() or { failed = true }
	assert failed
	my := MysqlConfig{
		host:   'db'
		port:   3306
		user:   'u'
		dbname: 'd'
	}
	assert my.dsn() == 'u@tcp(db:3306)/d'
}

fn test_workflow_cas() {
	mut w := new_workflow('cas-test')
	w.set_saved('k', '1') or { panic(err) }
	assert w.revision == 1
	mut w2 := new_workflow('cas-test')
	w2.load() or { panic(err) }
	w.set('k', '2')
	w.save() or { panic(err) }
	w2.set('k', 'stale')
	mut conflict := false
	w2.save_if_revision(1) or { conflict = true }
	assert conflict
	w2.load() or { panic(err) }
	w2.set('k', '3')
	w2.save_if_revision(2) or { panic(err) }
	assert w2.revision == 3
	assert w2.history().len == 3
	os.rm('storage/workflows/cas-test.json') or {}
	os.rm('storage/workflows/cas-test.json.log') or {}
}
