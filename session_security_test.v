module laravel

import os

// Session transport, logging redaction, and filesystem jailing tests.

fn test_session_codec_roundtrip() {
	codec := new_session_codec('cookie-secret-0123456789abcdef', 3600)
	assert codec.has_secret()
	mut s := new_session()
	old_sid := s.sid_of()
	s.put('user', 'amina')
	s.put('role', 'admin')
	cookie := codec.issue(mut s)
	assert cookie.starts_with('v1.')
	assert cookie.split('.').len == 3
	// issue rotates the sid (fixation protection).
	assert s.sid != old_sid
	mut restored := codec.restore(cookie) or { panic('restore must succeed') }
	assert restored.get('user') or { '' } == 'amina'
	assert restored.get('role') or { '' } == 'admin'
	assert restored.sid == s.sid
	// reissue preserves the sid across the normal response cycle.
	again := codec.reissue(restored)
	restored2 := codec.restore(again) or { panic('reissue restore must succeed') }
	assert restored2.sid == restored.sid
}

fn test_session_codec_rejects() {
	codec := new_session_codec('cookie-secret-0123456789abcdef', 3600)
	mut s := new_session()
	s.put('user', 'amina')
	cookie := codec.issue(mut s)
	parts := cookie.split('.')
	// Tampered payload.
	// Flip the FIRST character: the last base64 char can carry only padding
	// bits, so changing it may decode to the same bytes.
	bad_payload := if parts[1][0] == `A` { 'B' + parts[1][1..] } else { 'A' + parts[1][1..] }
	assert codec.restore('v1.${bad_payload}.${parts[2]}') == none
	// Tampered signature.
	bad_sig := if parts[2][0] == `A` { 'B' + parts[2][1..] } else { 'A' + parts[2][1..] }
	assert codec.restore('v1.${parts[1]}.${bad_sig}') == none
	// Wrong secret, missing secret, garbage.
	other := new_session_codec('different-secret', 3600)
	assert other.restore(cookie) == none
	empty := new_session_codec('', 3600)
	assert !empty.has_secret()
	assert empty.issue(mut s) == ''
	assert empty.restore(cookie) == none
	assert codec.restore('') == none
	assert codec.restore('v1.only') == none
}

fn test_session_codec_expiry() {
	mut s := new_session()
	s.put('user', 'amina')
	expired_codec := new_session_codec('cookie-secret', -10)
	cookie := expired_codec.issue(mut s)
	assert cookie != ''
	assert expired_codec.restore(cookie) == none
}

fn test_session_cookie_flags() {
	c := session_cookie('abc', true)
	assert c.http_only
	assert c.secure
	assert c.path == '/'
	assert c.same_site == .same_site_lax_mode
	clear := clear_session_cookie()
	assert clear.max_age < 0
	assert clear.http_only
}

fn test_session_sid_rotation() {
	mut s := new_session()
	a := s.sid_of()
	s.rotate_sid()
	assert s.sid_of() != a
	_ = a
}

fn test_log_redaction() {
	assert redact_secrets('user=amina password=hunter2 ok=1') == 'user=amina password=[redacted] ok=1'
	assert redact_secrets('token: abcdef retry=2') == 'token:[redacted] retry=2'
	assert redact_secrets('Authorization: Bearer deadbeef') == 'Authorization: Bearer [redacted]'
	assert redact_secrets('nothing sensitive here') == 'nothing sensitive here'
	assert redact_secrets('api_key="abc 123" done') == 'api_key="[redacted]" done'
	mut l := new_logger('test-redact', 'storage/logs/redact_test.log')
	l.level = .debug
	l.info('login user=amina password=hunter2')
	content := os.read_file('storage/logs/redact_test.log') or { '' }
	assert content.contains('password=[redacted]')
	assert !content.contains('hunter2')
	os.rm('storage/logs/redact_test.log') or {}
}

fn test_filesystem_jail() {
	os.mkdir_all('storage/app/jailtest') or {}
	f := new_filesystem('storage/app/jailtest')
	f.put('ok.txt', 'hi') or { panic(err) }
	assert (f.get('ok.txt') or { '' }) == 'hi'
	mut denied := false
	f.put('../escape.txt', 'x') or { denied = true }
	assert denied
	assert !os.is_file('storage/escape.txt')
	mut denied2 := false
	f.get('..\\escape.txt') or { denied2 = true }
	assert denied2
	os.rm('storage/app/jailtest/ok.txt') or {}
}
