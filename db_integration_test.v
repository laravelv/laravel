module laravel

import os

// SQLite integration: transactional DDL, lock-protected migrations,
// cross-table atomicity, file persistence across ORM instances.

fn test_transactional_ddl_rollback() {
	mut orm := new_orm(':memory:') or { panic(err) }
	mut failed := false
	orm.transaction(fn (mut tx ORM) ! {
		tx.exec_raw('CREATE TABLE tmp_ddl (id INTEGER PRIMARY KEY)')!
		tx.exec_raw('INSERT INTO tmp_ddl (id) VALUES (1)')!
		return error('abort')
	}) or { failed = true }
	assert failed
	assert orm.count('tmp_ddl') == 0
	// Committed DDL persists.
	orm.transaction(fn (mut tx ORM) ! {
		tx.exec_raw('CREATE TABLE tmp_ddl (id INTEGER PRIMARY KEY)')!
	}) or { panic(err) }
	assert orm.count('tmp_ddl') == 0
}

fn test_nested_savepoints_three_levels() {
	mut orm := new_orm(':memory:') or { panic(err) }
	orm.exec_raw('CREATE TABLE tmp_nest (id INTEGER PRIMARY KEY, v TEXT)') or { panic(err) }
	orm.transaction(fn (mut a ORM) ! {
		a.exec_raw("INSERT INTO tmp_nest (v) VALUES ('l1')")!
		a.transaction(fn (mut b ORM) ! {
			b.exec_raw("INSERT INTO tmp_nest (v) VALUES ('l2')")!
			b.transaction(fn (mut c ORM) ! {
				c.exec_raw("INSERT INTO tmp_nest (v) VALUES ('l3')")!
				return error('l3 abort')
			}) or {}
		})!
	}) or { panic(err) }
	assert orm.count('tmp_nest') == 2
}

fn test_file_lock_contention() {
	dir := os.join_path(os.temp_dir(), 'laravel_v_lock_test')
	os.rmdir_all(dir) or {}
	guard := acquire_file_lock(dir) or { panic(err) }
	mut held := false
	acquire_file_lock(dir) or { held = true }
	assert held
	guard.release()
	_ := acquire_file_lock(dir) or { panic('re-acquire must succeed') }
	with_file_lock(dir + '_w', fn () ! {}) or { panic(err) }
	os.rmdir_all(dir) or {}
	os.rmdir_all(dir + '_w') or {}
}

fn test_locked_migrations_idempotent() {
	dir := os.join_path(os.temp_dir(), 'laravel_v_miglock_test')
	os.rmdir_all(dir) or {}
	os.mkdir_all(dir) or { panic(err) }
	os.write_file('${dir}/001_a.sql', 'CREATE TABLE IF NOT EXISTS la (id INTEGER PRIMARY KEY);') or {
		panic(err)
	}
	os.write_file('${dir}/001_a.down.sql', 'DROP TABLE la;') or { panic(err) }
	lock_path := os.join_path(os.temp_dir(), 'laravel_v_miglock_test.lock')
	os.rmdir_all(lock_path) or {}
	mut orm := new_orm(':memory:') or { panic(err) }
	first := run_migrations_locked(mut orm, dir, lock_path) or { panic(err) }
	assert first == ['001_a.sql']
	second := run_migrations_locked(mut orm, dir, lock_path) or { panic(err) }
	assert second.len == 0
	assert latest_migration_batch(mut orm) == 1
	rolled := migrate_rollback_batch(mut orm, dir, 1) or { panic(err) }
	assert rolled == ['001_a.sql']
	os.rmdir_all(dir) or {}
	os.rmdir_all(lock_path) or {}
}

fn test_cross_table_atomicity() {
	mut orm := new_orm(':memory:') or { panic(err) }
	orm.exec_raw('CREATE TABLE t_tasks (id INTEGER PRIMARY KEY, title TEXT)') or { panic(err) }
	orm.exec_raw('CREATE TABLE t_notes (id INTEGER PRIMARY KEY, body TEXT)') or { panic(err) }
	mut failed := false
	orm.transaction(fn (mut tx ORM) ! {
		tx.exec_raw("INSERT INTO t_tasks (title) VALUES ('a')")!
		tx.exec_raw("INSERT INTO t_notes (body) VALUES ('b')")!
		return error('abort both')
	}) or { failed = true }
	assert failed
	assert orm.count('t_tasks') == 0
	assert orm.count('t_notes') == 0
	orm.transaction(fn (mut tx ORM) ! {
		tx.exec_raw("INSERT INTO t_tasks (title) VALUES ('a')")!
		tx.exec_raw("INSERT INTO t_notes (body) VALUES ('b')")!
	}) or { panic(err) }
	assert orm.count('t_tasks') == 1
	assert orm.count('t_notes') == 1
}

fn test_file_db_persistence_across_instances() {
	path := os.join_path(os.temp_dir(), 'laravel_v_filedb_test.sqlite')
	os.rm(path) or {}
	mut orm1 := new_orm(path) or { panic(err) }
	orm1.exec_raw('CREATE TABLE persist (id INTEGER PRIMARY KEY, v TEXT)') or { panic(err) }
	orm1.exec_raw("INSERT INTO persist (v) VALUES ('hi')") or { panic(err) }
	// New connection, same file: data + migrations survive.
	mut orm2 := new_orm(path) or { panic(err) }
	assert orm2.count('persist') == 1
	ensure_migrations_table(mut orm2) or { panic(err) }
	orm2.exec_raw("INSERT INTO schema_migrations (name, batch, applied_at) VALUES ('x.sql', 1, 1)") or {
		panic(err)
	}
	mut orm3 := new_orm(path) or { panic(err) }
	assert applied_migrations(mut orm3) == ['x.sql']
	os.rm(path) or {}
}
