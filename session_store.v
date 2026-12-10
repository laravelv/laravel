module laravel

import net.http
import os
import sync
import time
import x.json2

// Server-side session stores with lifecycle management.
//
// The `Session` value stays a plain string map; a store persists it under
// its `sid` with an expiry, and `SessionManager` binds the store to the
// signed-cookie transport (`SessionCodec`). Flash data, old input, and
// validation-error helpers live here too (used by templates + CSRF forms).
//
// Which backend when:
// - `MemorySessionStore`: tests, single-process dev (Mutex-guarded).
// - `FileSessionStore`: single-process persistence across restarts.
// - `DbSessionStore`: multi-process on a shared database.
// - `RedisSessionStore`: multi-process with automatic TTL expiry.
// All four preserve the same value semantics (get/put/forget/flash/old);
// pick per deployment, never per request.

// valid_sid accepts only cookie-safe ids (no separators, no traversal).
pub fn valid_sid(sid string) bool {
	if sid.len < 16 || sid.len > 128 {
		return false
	}
	for ch in sid {
		if !(ch >= `a` && ch <= `z`) && !(ch >= `A` && ch <= `Z`) && !(ch >= `0` && ch <= `9`) && ch != `-` && ch != `_` {
			return false
		}
	}
	return true
}

// SessionStore persists session values under a sid with expiry.
pub interface SessionStore {
mut:
	read(sid string) ?Session
	write(sid string, session Session, ttl_seconds int) !
	destroy(sid string) !
	gc() int
}

fn encode_session_data(data map[string]string, exp i64) string {
	return json2.encode({
		'exp':  exp.str()
		'data': json2.encode(data.clone(), json2.EncoderOptions{})
	}, json2.EncoderOptions{})
}

struct DecodedSession {
	exp  i64
	data map[string]string
}

fn decode_session_data(raw string) ?DecodedSession {
	outer := json2.decode[map[string]string](raw, json2.DecoderOptions{}) or {
		return none
	}
	exp := (outer['exp'] or { '' }).i64()
	inner := json2.decode[map[string]string](outer['data'] or { '' }, json2.DecoderOptions{}) or {
		return none
	}
	return DecodedSession{exp, inner}
}

fn session_expired(exp i64) bool {
	return exp <= 0 || time.now().unix() > exp
}

// MemorySessionStore is a Mutex-guarded in-process store. Ideal for tests;
// invisible to other processes and gone on restart.
pub struct MemorySessionStore {
mut:
	entries map[string]string
	mu      sync.Mutex
}

// new_memory_session_store creates an empty store.
pub fn new_memory_session_store() MemorySessionStore {
	return MemorySessionStore{
		entries: map[string]string{}
		mu:      sync.new_mutex()
	}
}

pub fn (mut s MemorySessionStore) read(sid string) ?Session {
	if !valid_sid(sid) {
		return none
	}
	s.mu.lock()
	raw := s.entries[sid] or {
		s.mu.unlock()
		return none
	}
	d := decode_session_data(raw) or {
		s.mu.unlock()
		return none
	}
	if session_expired(d.exp) {
		s.entries.delete(sid)
		s.mu.unlock()
		return none
	}
	mut out := new_session()
	out.sid = sid
	out.values = d.data.clone()
	s.mu.unlock()
	return out
}

pub fn (mut s MemorySessionStore) write(sid string, session Session, ttl_seconds int) ! {
	if !valid_sid(sid) {
		return error('session store: invalid sid')
	}
	exp := time.now().unix() + i64(ttl_seconds)
	s.mu.lock()
	s.entries[sid] = encode_session_data(session.values.clone(), exp)
	s.mu.unlock()
}

pub fn (mut s MemorySessionStore) destroy(sid string) ! {
	if !valid_sid(sid) {
		return error('session store: invalid sid')
	}
	s.mu.lock()
	s.entries.delete(sid)
	s.mu.unlock()
}

pub fn (mut s MemorySessionStore) gc() int {
	now := time.now().unix()
	mut n := 0
	s.mu.lock()
	for sid, raw in s.entries {
		d := decode_session_data(raw) or { continue }
		if now > d.exp {
			s.entries.delete(sid)
			n++
		}
	}
	s.mu.unlock()
	return n
}

// FileSessionStore persists one JSON file per sid (atomic tmp + rename).
// Survives restarts; single-process scope (last write wins per sid).
pub struct FileSessionStore {
pub:
	dir string
}

// new_file_session_store creates a store rooted at dir.
pub fn new_file_session_store(dir string) FileSessionStore {
	return FileSessionStore{dir}
}

fn (s FileSessionStore) path_for(sid string) !string {
	if !valid_sid(sid) {
		return error('session store: invalid sid')
	}
	return '${s.dir}/${sid}.session'
}

pub fn (s FileSessionStore) read(sid string) ?Session {
	path := s.path_for(sid) or { return none }
	raw := os.read_file(path) or { return none }
	d := decode_session_data(raw) or { return none }
	if session_expired(d.exp) {
		os.rm(path) or {}
		return none
	}
	mut out := new_session()
	out.sid = sid
	out.values = d.data.clone()
	return out
}

pub fn (s FileSessionStore) write(sid string, session Session, ttl_seconds int) ! {
	if !valid_sid(sid) {
		return error('session store: invalid sid')
	}
	os.mkdir_all(s.dir)!
	exp := time.now().unix() + i64(ttl_seconds)
	tmp := '${s.dir}/${sid}.session.tmp.${os.getpid()}'
	os.write_file(tmp, encode_session_data(session.values.clone(), exp))!
	os.mv(tmp, '${s.dir}/${sid}.session')!
}

pub fn (s FileSessionStore) destroy(sid string) ! {
	path := s.path_for(sid)!
	os.rm(path) or {}
}

pub fn (s FileSessionStore) gc() int {
	files := os.ls(s.dir) or { return 0 }
	now := time.now().unix()
	mut n := 0
	for f in files {
		if !f.ends_with('.session') {
			continue
		}
		raw := os.read_file('${s.dir}/${f}') or { continue }
		d := decode_session_data(raw) or { continue }
		if now > d.exp {
			os.rm('${s.dir}/${f}') or {}
			n++
		}
	}
	return n
}

// DbSessionStore persists sessions in a `sessions` table: multi-process on
// a shared database, crash-safe, GC via `gc()`.
pub struct DbSessionStore {
mut:
	orm ORM
}

// new_db_session_store creates the table when missing.
pub fn new_db_session_store(mut orm ORM) !DbSessionStore {
	orm.exec_raw('CREATE TABLE IF NOT EXISTS sessions (sid TEXT PRIMARY KEY, data TEXT NOT NULL, exp INTEGER NOT NULL)')!
	return DbSessionStore{orm}
}

pub fn (mut s DbSessionStore) read(sid string) ?Session {
	if !valid_sid(sid) {
		return none
	}
	rows := s.orm.db.exec('SELECT data, exp FROM sessions WHERE sid = ${quote_ident(sid)}') or {
		return none
	}
	if rows.len == 0 || rows[0].vals.len < 2 {
		return none
	}
	exp := rows[0].vals[1].i64()
	d := decode_session_data(rows[0].vals[0]) or { return none }
	if session_expired(exp) {
		s.orm.exec_raw('DELETE FROM sessions WHERE sid = ${quote_ident(sid)}') or {}
		return none
	}
	mut out := new_session()
	out.sid = sid
	out.values = d.data.clone()
	return out
}

pub fn (mut s DbSessionStore) write(sid string, session Session, ttl_seconds int) ! {
	if !valid_sid(sid) {
		return error('session store: invalid sid')
	}
	exp := time.now().unix() + i64(ttl_seconds)
	raw := encode_session_data(session.values.clone(), exp)
	s.orm.exec_raw('INSERT INTO sessions (sid, data, exp) VALUES (${quote_ident(sid)}, ${quote_ident(raw)}, ${exp}) ON CONFLICT(sid) DO UPDATE SET data = excluded.data, exp = excluded.exp')!
}

pub fn (mut s DbSessionStore) destroy(sid string) ! {
	if !valid_sid(sid) {
		return error('session store: invalid sid')
	}
	s.orm.exec_raw('DELETE FROM sessions WHERE sid = ${quote_ident(sid)}')!
}

pub fn (mut s DbSessionStore) gc() int {
	now := time.now().unix()
	s.orm.exec_raw('DELETE FROM sessions WHERE exp < ${now}') or { return 0 }
	rows := s.orm.db.exec('SELECT changes()') or { return 0 }
	if rows.len == 0 || rows[0].vals.len == 0 {
		return 0
	}
	return rows[0].vals[0].int()
}

// RedisSessionStore persists sessions as `sess:<sid>` with native TTL.
// Expiry is enforced by Redis itself; `gc` is a no-op returning 0.
pub struct RedisSessionStore {
pub:
	prefix string = 'sess:'
mut:
	cache RedisCache
}

// new_redis_session_store creates a disconnected store; call `connect`.
pub fn new_redis_session_store(host string, port int) RedisSessionStore {
	return RedisSessionStore{
		cache: new_redis_cache(host, port)
	}
}

// connect dials Redis.
pub fn (mut s RedisSessionStore) connect() ! {
	s.cache.connect()!
}

pub fn (mut s RedisSessionStore) read(sid string) ?Session {
	if !valid_sid(sid) {
		return none
	}
	raw := s.cache.get('${s.prefix}${sid}') or { return none }
	d := decode_session_data(raw) or { return none }
	if session_expired(d.exp) {
		s.cache.forget('${s.prefix}${sid}') or {}
		return none
	}
	mut out := new_session()
	out.sid = sid
	out.values = d.data.clone()
	return out
}

pub fn (mut s RedisSessionStore) write(sid string, session Session, ttl_seconds int) ! {
	if !valid_sid(sid) {
		return error('session store: invalid sid')
	}
	exp := time.now().unix() + i64(ttl_seconds)
	s.cache.put('${s.prefix}${sid}', encode_session_data(session.values.clone(), exp),
		ttl_seconds)!
}

pub fn (mut s RedisSessionStore) destroy(sid string) ! {
	if !valid_sid(sid) {
		return error('session store: invalid sid')
	}
	s.cache.forget('${s.prefix}${sid}')!
}

// gc is a no-op: Redis expires keys natively. Kept for the interface.
pub fn (mut s RedisSessionStore) gc() int {
	return 0
}

// SessionCookieOptions controls the Set-Cookie flags for session cookies.
pub struct SessionCookieOptions {
pub:
	name      string = 'laravelv_session'
	path      string = '/'
	domain    string
	secure    bool          = true
	max_age   int           = 7200
	same_site http.SameSite = .same_site_lax_mode
}

// session_cookie_full builds a Set-Cookie with explicit flags. Production:
// `secure: true` (HTTPS), `HttpOnly` always, `SameSite=Lax` minimum.
pub fn session_cookie_full(value string, opts SessionCookieOptions) http.Cookie {
	return http.Cookie{
		name:      opts.name
		value:     value
		path:      opts.path
		domain:    opts.domain
		max_age:   opts.max_age
		secure:    opts.secure
		http_only: true
		same_site: opts.same_site
	}
}

// SessionManager binds a store to the signed-cookie transport.
pub struct SessionManager {
pub:
	ttl_seconds int = 7200
mut:
	store SessionStore
	codec SessionCodec
}

// new_session_manager creates a manager with a store and codec. The codec
// must carry the persistent secret (fail-closed otherwise).
pub fn new_session_manager(store SessionStore, codec SessionCodec, ttl_seconds int) SessionManager {
	mut ttl := ttl_seconds
	if ttl <= 0 {
		ttl = 7200
	}
	return SessionManager{
		store:       store
		codec:       codec
		ttl_seconds: ttl
	}
}

// start restores the session from a presented cookie value, or returns a
// fresh session (with minted sid) when absent/invalid/expired.
pub fn (mut m SessionManager) start(cookie_value string) Session {
	if cookie_value != '' {
		if mut s := m.codec.restore(cookie_value) {
			if stored := m.store.read(s.sid) {
				return stored
			}
			// The store is authoritative: a missing record means the session
			// was destroyed, expired, or garbage-collected. Honoring the signed
			// payload here would resurrect logged-out sessions.
			return new_session()
		}
	}
	return new_session()
}

// save persists the session and returns the cookie value to send. The sid
// is minted on first save; use `regenerate` on privilege change.
pub fn (mut m SessionManager) save(mut session Session) !string {
	if m.codec.secret == '' {
		return error('session manager: codec has no secret')
	}
	if session.sid == '' || !valid_sid(session.sid) {
		session.rotate_sid()
		if session.sid == '' {
			return error('session manager: CSPRNG unavailable')
		}
	}
	cookie := m.codec.reissue(session)
	if cookie == '' {
		return error('session manager: cannot sign session')
	}
	m.store.write(session.sid, session, m.ttl_seconds)!
	return cookie
}

// regenerate rotates the sid (fixation protection), destroys the old server
// record, and returns the new cookie value. Call on login/logout.
pub fn (mut m SessionManager) regenerate(mut session Session) !string {
	old := session.sid
	session.rotate_sid()
	if session.sid == '' {
		return error('session manager: CSPRNG unavailable')
	}
	cookie := m.codec.reissue(session)
	if cookie == '' {
		return error('session manager: cannot sign session')
	}
	m.store.write(session.sid, session, m.ttl_seconds)!
	if old != '' && old != session.sid {
		m.store.destroy(old) or {}
	}
	return cookie
}

// destroy removes the server record and clears the value.
pub fn (mut m SessionManager) destroy(mut session Session) ! {
	if session.sid != '' {
		m.store.destroy(session.sid) or {}
	}
	session.flush()
	session.rotate_sid()
}

// flash stages a value for the NEXT request only (one-shot messages).
pub fn flash(mut s Session, key string, value string) {
	s.put('_flash_new.' + key, value)
}

// age_flash promotes staged flash to visible and drops consumed flash.
// Call once per request after restore, before rendering.
pub fn age_flash(mut s Session) {
	mut drop := []string{}
	for k, _ in s.values {
		if k.starts_with('_flash.') {
			drop << k
		}
	}
	for k in drop {
		s.values.delete(k)
	}
	mut promote := map[string]string{}
	for k, v in s.values {
		if k.starts_with('_flash_new.') {
			promote[k.all_after('_flash_new.')] = v
		}
	}
	for k, _ in s.values {
		if k.starts_with('_flash_new.') {
			s.values.delete(k)
		}
	}
	_ = promote
	for k, v in promote {
		s.values['_flash.' + k] = v
	}
}

// get_flash reads a visible flash value (none when missing/consumed).
pub fn get_flash(s Session, key string) ?string {
	value := s.values['_flash.' + key] or { return none }
	return value
}

// flash_input stages every submitted field for redisplay after a failed
// validation round-trip.
pub fn flash_input(mut s Session, data map[string]string) {
	for k, v in data {
		s.put('_old.' + k, v)
	}
}

// old returns the redisplayed input for key, else `default_`.
pub fn old_input(s Session, key string, default_ string) string {
	return s.values['_old.' + key] or { default_ }
}

// field_error returns the validation message for a field, if any.
pub fn field_error(errors map[string]string, field string) ?string {
	message := errors[field] or { return none }
	return message
}

// has_error reports whether a field failed validation.
pub fn has_error(errors map[string]string, field string) bool {
	return field in errors
}

// error_list_html renders escaped `<ul class="errors">` for a form.
pub fn error_list_html(errors map[string]string) string {
	if errors.len == 0 {
		return ''
	}
	mut keys := errors.keys()
	keys.sort()
	mut out := '<ul class="errors">'
	for k in keys {
		out += '<li>' + escape_html(k + ': ' + errors[k]) + '</li>'
	}
	return out + '</ul>'
}

// form_open renders `<form action method>` plus the CSRF token and a hidden
// `_method` override for PUT/PATCH/DELETE (browsers only send GET/POST).
pub fn form_open(mut session Session, action string, method string) string {
	upper := method.to_upper()
	real := if upper == 'GET' || upper == 'POST' { upper } else { 'POST' }
	mut out := '<form action="' + escape_html(action) + '" method="' + real + '">'
	if real != upper {
		out += '<input type="hidden" name="_method" value="' + upper + '">'
	}
	if upper != 'GET' {
		out += csrf_field(mut session)
	}
	return out
}
