module laravel

import os

// P0 security regression tests: HMAC access tokens, opaque refresh rotation,
// random one-time tokens, CSRF, and escaped views.

fn test_auth_token_roundtrip() {
	a := new_auth_with_secret('test-secret-0123456789abcdef', 'laravelv-test', 'test-suite',
		3600)
	token := a.issue_token('amina')
	assert token.starts_with('v1.')
	assert token.split('.').len == 5
	assert a.verify_token(token) or { '' } == 'amina'
	assert a.check_token(token)
	assert a.user_from_token(token) or { '' } == 'amina'
}

fn test_auth_token_forgery_rejected() {
	a := new_auth_with_secret('test-secret-0123456789abcdef', '', '', 3600)
	token := a.issue_token('amina')
	parts := token.split('.')
	// Flip the FIRST character: the last base64 char can carry only padding
	// bits, so changing it may decode to the same signature bytes.
	mut bad_sig := parts[4]
	bad_sig = if bad_sig[0] == `A` { 'B' + bad_sig[1..] } else { 'A' + bad_sig[1..] }
	bad := '${parts[0]}.${parts[1]}.${parts[2]}.${parts[3]}.${bad_sig}'
	assert !a.check_token(bad)
	// Tampered subject keeps a valid shape but must fail the MAC.
	other := new_auth_with_secret('test-secret-0123456789abcdef', '', '', 3600)
	admin_token := other.issue_token('admin')
	admin_parts := admin_token.split('.')
	mixed := '${parts[0]}.${admin_parts[1]}.${parts[2]}.${parts[3]}.${parts[4]}'
	assert !a.check_token(mixed)
	// Garbage inputs fail closed.
	assert !a.check_token('')
	assert !a.check_token('v1.only.two')
	assert !a.check_token('payload.signature')
}

fn test_auth_token_expiry() {
	a := new_auth_with_secret('test-secret-0123456789abcdef', '', '', 3600)
	expired := a.issue_token_with_ttl('amina', -10)
	assert expired != ''
	assert !a.check_token(expired)
	live := a.issue_token_with_ttl('amina', 600)
	assert a.check_token(live)
}

fn test_auth_token_secret_binding() {
	a := new_auth_with_secret('correct-secret', '', '', 3600)
	b := new_auth_with_secret('wrong-secret', '', '', 3600)
	token := a.issue_token('amina')
	assert a.check_token(token)
	assert !b.check_token(token)
	// Legacy pre-0.6 format (static-secret HMAC, no expiry) is rejected.
	import_legacy := 'dXNlcjE=.' + 'anything'
	assert !a.check_token(import_legacy)
}

fn test_auth_token_issuer_audience() {
	iss := new_auth_with_secret('s', 'my-app', 'web', 3600)
	token := iss.issue_token('amina')
	assert iss.check_token(token)
	other_iss := new_auth_with_secret('s', 'other-app', 'web', 3600)
	assert !other_iss.check_token(token)
	other_aud := new_auth_with_secret('s', 'my-app', 'api', 3600)
	assert !other_aud.check_token(token)
}

fn test_auth_missing_secret_fails_closed() {
	a := new_auth_with_secret('', '', '', 3600)
	assert !a.has_secret()
	assert a.issue_token('amina') == ''
	assert !a.check_token('v1.eC5hbWluYQ.9999999999.n.sig')
}

fn test_auth_key_rotation() {
	mut a := new_auth_with_secret('old-secret', '', '', 3600)
	old_token := a.issue_token('amina')
	a.rotate_secret('new-secret')
	// Previous-secret tokens verify during the rotation window.
	assert a.check_token(old_token)
	new_token := a.issue_token('amina')
	assert a.check_token(new_token)
	// Unknown third secret never verifies.
	third := new_auth_with_secret('third-secret', '', '', 3600)
	assert !third.check_token(old_token)
	assert !third.check_token(new_token)
}

fn test_auth_refresh_rotation_single_use() {
	mut a := new_auth_with_secret('refresh-secret', '', '', 3600)
	rt := a.issue_refresh_token('amina')
	assert rt.starts_with('lr_')
	assert a.verify_refresh_token(rt) or { '' } == 'amina'
	access := a.refresh(rt) or { panic('refresh must succeed') }
	assert a.check_token(access)
	// Concurrent replay of the same refresh token fails: it was consumed.
	mut failed := false
	a.refresh(rt) or { failed = true }
	assert failed
	assert a.verify_refresh_token(rt) == none
}

fn test_auth_refresh_revocation() {
	mut a := new_auth_with_secret('refresh-secret', '', '', 3600)
	rt1 := a.issue_refresh_token('amina')
	rt2 := a.issue_refresh_token('amina')
	other := a.issue_refresh_token('bilal')
	a.revoke_refresh_token(rt1)
	assert a.verify_refresh_token(rt1) == none
	assert a.verify_refresh_token(rt2) or { '' } == 'amina'
	a.revoke_user_tokens('amina')
	assert a.verify_refresh_token(rt2) == none
	assert a.verify_refresh_token(other) or { '' } == 'bilal'
	a.prune_expired_refresh_tokens()
}

fn test_auth_passwords() {
	a := new_auth_with_secret('pw-secret', '', '', 3600)
	hash := a.hash_password('s3cret-pw') or { panic(err) }
	assert a.check_password('s3cret-pw', hash)
	assert !a.check_password('wrong', hash)
	assert !a.check_password('s3cret-pw', 'not-a-hash')
}

fn test_password_reset_single_use() {
	mut p := new_password_resets(3600)
	tok := p.issue('amina')
	assert tok.starts_with('pr_')
	assert p.verify(tok) or { '' } == 'amina'
	assert p.consume(tok) or { '' } == 'amina'
	// Second consume fails: single-use.
	mut failed := false
	p.consume(tok) or { failed = true }
	assert failed
	// Forged and legacy-format tokens fail.
	assert p.verify('pr_forged') == none
	assert p.verify('reset.amina.1234.1') == none
}

fn test_email_verify_and_remember() {
	mut e := new_email_verifier(86400)
	etok := e.issue('amina')
	assert etok.starts_with('ev_')
	assert e.consume(etok) or { '' } == 'amina'
	mut failed := false
	e.consume(etok) or { failed = true }
	assert failed
	mut r := new_remember_me()
	rmtok := r.issue('amina')
	assert rmtok.starts_with('rm_')
	assert r.verify(rmtok) or { '' } == 'amina'
	r.forget(rmtok)
	assert r.verify(rmtok) == none
}

fn test_csrf_flow() {
	mut s := new_session()
	t1 := csrf_token(mut s)
	assert t1.starts_with('csrf_')
	// Stable within the session.
	assert csrf_token(mut s) == t1
	assert csrf_verify(s, t1)
	assert !csrf_verify(s, 'csrf_forged')
	assert !csrf_verify(s, '')
	// Safe methods and exclusions skip verification.
	opts := CsrfOptions{ excluded_paths: ['/webhook'] }
	assert csrf_verify_request(s, 'GET', '/form', '', opts)
	assert csrf_verify_request(s, 'POST', '/webhook', '', opts)
	assert !csrf_verify_request(s, 'POST', '/form', 'wrong', opts)
	assert csrf_verify_request(s, 'POST', '/form', t1, opts)
	// Rotation mints a fresh token and invalidates the old one.
	csrf_rotate(mut s)
	t2 := csrf_token(mut s)
	assert t2 != t1
	assert !csrf_verify(s, t1)
	assert csrf_verify(s, t2)
	field := csrf_field(mut s)
	assert field.contains(t2)
}

fn test_view_escapes_by_default() {
	escaped := escape_html('<script>alert("x")</script>')
	assert escaped == '&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt;'
	assert escape_html("a'b&c") == 'a&#39;b&amp;c'
}

fn test_workflow_save_load_honest() {
	mut w := new_workflow('sec-test')
	w.set_saved('k', 'v') or { panic(err) }
	assert w.exists()
	mut w2 := new_workflow('sec-test')
	w2.load() or { panic(err) }
	assert w2.get('k') or { '' } == 'v'
	// Missing files and corrupt JSON are errors, not silent empty state.
	mut missing := new_workflow('sec-test-nope')
	mut failed := false
	missing.load() or { failed = true }
	assert failed
	os.write_file('storage/workflows/sec-test-nope.json', 'not-json{{{') or { panic(err) }
	mut corrupt := new_workflow('sec-test-nope')
	mut failed2 := false
	corrupt.load() or { failed2 = true }
	assert failed2
	os.rm('storage/workflows/sec-test.json') or {}
	os.rm('storage/workflows/sec-test-nope.json') or {}
}
