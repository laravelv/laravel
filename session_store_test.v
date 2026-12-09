module laravel

import os

fn check_session_store(mut store SessionStore) {
	mut s := new_session()
	s.put('user', 'amina')
	sid := s.sid_of()
	assert valid_sid(sid)
	assert !valid_sid('../evil')
	assert !valid_sid('')
	assert !valid_sid('short')
	store.write(sid, s, 3600) or { panic(err) }
	mut back := store.read(sid) or { panic('must restore') }
	assert back.get('user') or { '' } == 'amina'
	assert back.sid == sid
	store.destroy(sid) or { panic(err) }
	assert store.read(sid) == none
	// Expired entries read as missing.
	mut e := new_session()
	store.write(e.sid_of(), e, -10) or { panic(err) }
	assert store.read(e.sid) == none
	assert store.gc() >= 0
	// Invalid sids fail closed.
	assert store.read('../evil') == none
	mut w := new_session()
	mut bad := false
	store.write('..', w, 60) or { bad = true }
	assert bad
}

fn test_session_stores_roundtrip() {
	mut mem := new_memory_session_store()
	check_session_store(mut mem)
	dir := os.join_path(os.temp_dir(), 'laravel_v_sess_test')
	os.rmdir_all(dir) or {}
	mut file := new_file_session_store(dir)
	check_session_store(mut file)
	os.rmdir_all(dir) or {}
	mut orm := new_orm(':memory:') or { panic(err) }
	mut dbs := new_db_session_store(mut orm) or { panic(err) }
	check_session_store(mut dbs)
}

fn test_session_manager_lifecycle() {
	codec := new_session_codec('manager-secret-0123456789', 3600)
	mut mgr := new_session_manager(new_memory_session_store(), codec, 3600)
	mut s := mgr.start('')
	assert s.sid != ''
	s.put('user', 'amina')
	cookie := mgr.save(mut s) or { panic(err) }
	assert cookie.starts_with('v1.')
	mut s2 := mgr.start(cookie)
	assert s2.get('user') or { '' } == 'amina'
	first_sid := s2.sid
	cookie2 := mgr.regenerate(mut s2) or { panic(err) }
	assert s2.sid != first_sid
	assert cookie2 != cookie
	// Old cookie still verifies cryptographically but the server record is
	// gone; start falls back to the signed payload (no foreign data).
	mut s3 := mgr.start(cookie)
	_ = s3
	mgr.destroy(mut s2) or { panic(err) }
	assert mgr.start(cookie2).get('user') or { 'gone' } == 'gone'
	// Missing codec secret fails closed before touching the store.
	mut bad := new_session_manager(new_memory_session_store(), new_session_codec('', 3600), 3600)
	mut bs := new_session()
	bs.put('user', 'x')
	mut failed := false
	bad.save(mut bs) or { failed = true }
	assert failed
}

fn test_flash_and_forms() {
	mut s := new_session()
	flash(mut s, 'ok', 'saved')
	// Not visible before aging (next-request semantics).
	assert get_flash(s, 'ok') == none
	age_flash(mut s)
	assert (get_flash(s, 'ok') or { '' }) == 'saved'
	age_flash(mut s)
	assert get_flash(s, 'ok') == none
	// Old input + errors.
	flash_input(mut s, {
		'email': 'a@x.io'
	})
	assert old_input(s, 'email', '') == 'a@x.io'
	assert old_input(s, 'missing', 'd') == 'd'
	errs := {
		'email': 'must be valid'
	}
	assert (field_error(errs, 'email') or { '' }) == 'must be valid'
	assert has_error(errs, 'email')
	assert !has_error(errs, 'name')
	html := error_list_html(errs)
	assert html.contains('<ul class="errors">')
	assert html.contains('must be valid')
	assert error_list_html(map[string]string{}) == ''
	// Form helpers escape + carry CSRF for state-changing methods.
	form := form_open(mut s, '/tasks?a=1&b=2', 'PUT')
	assert form.contains('method="POST"')
	assert form.contains('name="_method" value="PUT"')
	assert form.contains('name="_token"')
	assert form.contains('action="/tasks?a=1&amp;b=2"')
	get_form := form_open(mut s, '/q', 'GET')
	assert get_form.contains('method="GET"')
	assert !get_form.contains('_token')
	c := session_cookie_full('v', SessionCookieOptions{
		name:   'sess'
		secure: false
	})
	assert c.name == 'sess' && !c.secure && c.http_only
}

fn test_redis_session_store_skip() {
	mut s := new_redis_session_store('127.0.0.1', 6379)
	s.connect() or {
		// No server here: skip, do not fail.
		return
	}
	mut sess := new_session()
	sess.put('user', 'amina')
	s.write(sess.sid_of(), sess, 60) or { panic(err) }
	back := s.read(sess.sid) or { panic('must restore') }
	assert back.get('user') or { '' } == 'amina'
	s.destroy(sess.sid) or { panic(err) }
	assert s.read(sess.sid) == none
}
