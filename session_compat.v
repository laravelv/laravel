module laravel

import laravelv.session
import net.http

// Compatibility layer for the session split: `laravelv.session` is now the
// canonical implementation of the session value and its signed-cookie
// transport. These aliases keep `laravel.Session` and `laravel.SessionCodec`
// working without a second copy of the code. Stores that integrate with the
// framework (database via ORM, Redis) stay in session_store.v.

// Session is the canonical session value from laravelv.session.
pub type Session = session.Session

// SessionCodec is the canonical signed-cookie transport.
pub type SessionCodec = session.SessionCodec

// new_session creates an empty session with a minted sid.
pub fn new_session() Session {
	return session.new_session()
}

// new_session_codec creates a signed-cookie transport.
pub fn new_session_codec(secret string, ttl_seconds int) SessionCodec {
	return session.new_session_codec(secret, ttl_seconds)
}

// session_cookie builds the Set-Cookie value for a session.
pub fn session_cookie(value string, secure bool) http.Cookie {
	return session.session_cookie(value, secure)
}

// clear_session_cookie expires the session cookie immediately.
pub fn clear_session_cookie() http.Cookie {
	return session.clear_session_cookie()
}

// random_session_nonce returns a crypto-random per-request nonce.
pub fn random_session_nonce() string {
	return session.random_session_nonce()
}
