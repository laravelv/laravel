module laravel

import os
import time

// P1 infrastructure tests: transactions, tracked migrations, throttle,
// durable queue, mail fake + SMTP validation, offline S3 presign, factory
// states. Redis tests run against a live server when reachable and skip
// otherwise (documented in WORKSPACE_PROGRESS.md).

fn test_transaction_commit_and_rollback() {
	mut orm := new_orm(':memory:') or { panic(err) }
	orm.exec_raw('CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)') or { panic(err) }
	orm.transaction(fn (mut tx ORM) ! {
		tx.exec_raw("INSERT INTO t (v) VALUES ('a')")!
	}) or { panic(err) }
	assert orm.count('t') == 1
	mut failed := false
	orm.transaction(fn (mut tx ORM) ! {
		tx.exec_raw("INSERT INTO t (v) VALUES ('b')")!
		return error('boom')
	}) or { failed = true }
	assert failed
	assert orm.count('t') == 1
	// Nested: inner rolls back, outer commits.
	orm.transaction(fn (mut tx ORM) ! {
		tx.exec_raw("INSERT INTO t (v) VALUES ('c')")!
		tx.transaction(fn (mut inner ORM) ! {
			inner.exec_raw("INSERT INTO t (v) VALUES ('d')")!
			return error('inner boom')
		}) or {}
	}) or { panic(err) }
	assert orm.count('t') == 2
}

fn test_tracked_migrations() {
	dir := os.join_path(os.temp_dir(), 'laravel_v_mig_test')
	os.rmdir_all(dir) or {}
	os.mkdir_all(dir) or { panic(err) }
	os.write_file('${dir}/001_create_a.sql', 'CREATE TABLE a (id INTEGER PRIMARY KEY, v TEXT);') or {
		panic(err)
	}
	os.write_file('${dir}/001_create_a.down.sql', 'DROP TABLE a;') or { panic(err) }
	os.write_file('${dir}/002_create_b.sql', 'CREATE TABLE b (id INTEGER PRIMARY KEY, v TEXT);') or {
		panic(err)
	}
	os.write_file('${dir}/002_create_b.down.sql', 'DROP TABLE b;') or { panic(err) }
	mut orm := new_orm(':memory:') or { panic(err) }
	applied := run_migrations_tracked(mut orm, dir) or { panic(err) }
	assert applied == ['001_create_a.sql', '002_create_b.sql']
	// Re-run is a no-op (idempotent).
	again := run_migrations_tracked(mut orm, dir) or { panic(err) }
	assert again.len == 0
	status := migration_status(mut orm, dir)
	assert status.len == 2
	assert status[0].applied && status[0].batch == 1
	// Roll back the latest batch.
	rolled := migrate_rollback_batch(mut orm, dir, latest_migration_batch(mut orm)) or {
		panic(err)
	}
	assert rolled.len == 2
	assert applied_migrations(mut orm).len == 0
	os.rmdir_all(dir) or {}
}

fn test_throttle() {
	mut cache := new_cache()
	t := new_throttle(2, 60)
	assert t.check(&cache, 'ip:1.2.3.4')
	assert t.check(&cache, 'ip:1.2.3.4')
	assert !t.check(&cache, 'ip:1.2.3.4')
	assert t.remaining(&cache, 'ip:1.2.3.4') == 0
	assert t.check(&cache, 'ip:5.6.7.8')
	assert t.remaining(&cache, 'ip:5.6.7.8') == 1
}

fn ok_job(payload string, mut app Application) ! {
	mut c := app.make[Cache]()
	c.put('job_ran', payload, 60)
}

fn flaky_job(payload string, mut app Application) ! {
	_ = payload
	_ = app
	return error('always fails')
}

fn test_durable_queue() {
	mut orm := new_orm(':memory:') or { panic(err) }
	mut reg := new_job_registry()
	reg.register('ok', ok_job)
	reg.register('flaky', flaky_job)
	mut app := new_application()
	app.bind[Cache](new_cache())
	mut dq := new_db_queue(mut orm, reg) or { panic(err) }
	dq.dispatch('default', 'ok', 'hello', 0, 3) or { panic(err) }
	assert dq.queue_size('default') == 1
	n := dq.work('default', 'w1', mut app, 10) or { panic(err) }
	assert n == 1
	assert (app.make[Cache]().get[string]('job_ran') or { '' }) == 'hello'
	assert dq.queue_size('default') == 0
	// Failing job retries then dead-letters.
	dq.dispatch('default', 'flaky', '{}', 0, 2) or { panic(err) }
	dq.work_once('default', 'w1', mut app) or { panic(err) }
	assert dq.queue_size('default') == 1
	// Force the backoff window open and run again -> dead letter.
	orm.exec_raw('UPDATE jobs SET available_at = 0') or { panic(err) }
	dq.work_once('default', 'w1', mut app) or { panic(err) }
	assert dq.queue_size('default') == 0
	assert dq.failed_count() == 1
	// Unknown job names dead-letter immediately.
	dq.dispatch('default', 'nope', '{}', 0, 5) or { panic(err) }
	dq.work_once('default', 'w1', mut app) or { panic(err) }
	assert dq.failed_count() == 2
	// Delayed jobs wait.
	dq.dispatch('default', 'ok', 'later', 3600, 3) or { panic(err) }
	more := dq.work_once('default', 'w1', mut app) or { panic(err) }
	assert !more
	// Crash recovery: stuck reservations are reclaimed.
	orm.exec_raw('UPDATE jobs SET reserved_at = 1, reserved_by = "dead"') or { panic(err) }
	assert dq.reclaim_stuck('default', 60) == 1
}

fn test_mail_fake_and_smtp_validation() {
	mut f := new_mail_fake()
	mut m := new_mailable('a@x.io', 'Hi', 'Body')
	m.html('<b>Body</b>')
	m.attach('a.txt', 'data'.bytes())
	f.send(m) or { panic(err) }
	assert f.count() == 1
	assert f.sent_to('a@x.io').len == 1
	assert (f.last() or { panic('none') }).html_body == '<b>Body</b>'
	f.clear()
	assert f.count() == 0
	mut bad := false
	f.send(new_mailable('', 'S', 'B')) or { bad = true }
	assert bad
	// SMTP validation is offline: no network touched.
	smtp := new_smtp_mailer(SmtpConfig{
		host: '127.0.0.1'
		from: 'n@n.io'
	})
	mut no_to := false
	smtp.send(new_mailable('', 'S', 'B')) or { no_to = true }
	assert no_to
	both := new_smtp_mailer(SmtpConfig{
		host:     '127.0.0.1'
		tls:      true
		starttls: true
	})
	mut both_bad := false
	both.send(new_mailable('a@x.io', 'S', 'B')) or { both_bad = true }
	assert both_bad
}

fn test_s3_offline_signing() {
	mut s3fs := new_s3_filesystem(S3Config{
		endpoint: 'https://s3.us-east-1.amazonaws.com'
		bucket:   'my-bucket'
		key:      'AKIDEXAMPLE'
		secret:   'secret'
		region:   'us-east-1'
	})
	// Pure SigV4: no network. Asserts the real signing path is wired.
	url := s3fs.presigned_url('reports/2026.pdf', 3600) or { panic(err) }
	assert url.contains('X-Amz-Signature=')
	assert url.contains('my-bucket')
	assert url.contains('reports')
	mut trav := false
	s3fs.put('../evil', 'x') or { trav = true }
	assert trav
	assert !s3fs.exists('../evil')
}

fn test_factory_states() {
	mut f := new_factory('users')
	f.set('role', 'user')
	a := f.make()
	b := f.with_state({
		'role': 'admin'
	})
	assert a['sequence'] == '1'
	assert a['role'] == 'user'
	assert b['role'] == 'admin'
	assert b['sequence'] == '2'
	rows := f.times(3)
	assert rows.len == 3
	assert rows[2]['sequence'] == '5'
}

fn test_redis_live_or_skip() {
	mut c := new_redis_cache('127.0.0.1', 6379)
	c.connect() or {
		// No server here (CI without services): skip, do not fail.
		return
	}
	c.put('laravel_v_test', 'v', 60) or { panic(err) }
	assert (c.get('laravel_v_test') or { '' }) == 'v'
	assert c.has('laravel_v_test')
	assert (c.increment('laravel_v_counter') or { 0 }) >= 1
	c.forget('laravel_v_counter') or {}
	added := c.add('laravel_v_add', '1', 60) or { panic(err) }
	assert added
	assert !(c.add('laravel_v_add', '2', 60) or { false })
	mut first_lock := new_redis_lock(mut c.conn, 'laravel_v_lock', 10, 'test-owner')
	assert first_lock.acquire() or { panic(err) }
	assert !(first_lock.acquire() or { false })
	mut other := new_redis_lock(mut c.conn, 'laravel_v_lock', 10, 'other-owner')
	// Other owner must NOT release our lock.
	assert !(other.release() or { false })
	assert first_lock.release() or { panic(err) }
	assert redis_throttle_hit(mut c.conn, 'laravel_v_thr', 2, 60) or { panic(err) }
	assert redis_throttle_hit(mut c.conn, 'laravel_v_thr', 2, 60) or { panic(err) }
	assert !(redis_throttle_hit(mut c.conn, 'laravel_v_thr', 2, 60) or { panic(err) })
	c.forget('laravel_v_test') or {}
	c.forget('laravel_v_add') or {}
	c.forget('laravel_v_thr') or {}
	_ = time.now()
}
