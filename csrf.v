module laravel

import encoding.base64
import crypto.hmac
import crypto.rand

// CSRF protection helpers bound to an explicit `Session` value.
//
// Usage (server-rendered form):
//
// ```v
// // handler rendering the form:
// hidden := laravel.csrf_field(mut session)
//
// // handler processing POST/PUT/PATCH/DELETE:
// submitted := form['_token'] or { '' }
// if !laravel.csrf_verify(session, submitted) {
//     return ctx.text('invalid csrf token')
// }
// ```
//
// Stateless JSON APIs that authenticate with an `Authorization` bearer token
// (never auto-sent by browsers) do not need CSRF; apply these helpers to
// cookie/session browser flows. `CsrfOptions.excluded_paths` lets the app
// exempt specific paths (e.g. webhooks — prefer signed webhook secrets over
// exemptions). There is intentionally no global middleware here: sessions
// are explicit values in Laravel V, so the handler passes its own session.
pub struct CsrfOptions {
pub:
	// excluded_paths are exact paths skipped by `csrf_verify_request`.
	excluded_paths []string
	// field_name is the form field carrying the token.
	field_name string = '_token'
}

// csrf_token returns the session's CSRF token, generating and storing a fresh
// crypto-random one when absent. Returns '' when the CSPRNG fails.
pub fn csrf_token(mut session Session) string {
	if existing := session.get('_csrf') {
		if existing != '' {
			return existing
		}
	}
	mut buf := []u8{len: 32}
	rand.read(mut buf) or { return '' }
	token := 'csrf_' + base64.url_encode(buf)
	session.put('_csrf', token)
	return token
}

// csrf_verify constant-time compares the submitted token against the session
// token. Unknown/missing sessions and empty submissions fail closed.
pub fn csrf_verify(session Session, submitted string) bool {
	expected := session.get('_csrf') or { return false }
	if expected == '' || submitted == '' {
		return false
	}
	return hmac.equal(expected.bytes(), submitted.bytes())
}

// csrf_field renders the hidden form input carrying the session token.
// The value is safe to embed: tokens are base64url (`A-Za-z0-9-_`).
pub fn csrf_field(mut session Session) string {
	token := csrf_token(mut session)
	return '<input type="hidden" name="_token" value="${token}">'
}

// csrf_should_check reports whether `method`+`path` needs a token: only
// state-changing methods on non-excluded paths.
pub fn csrf_should_check(method string, path string, opts CsrfOptions) bool {
	match method.to_upper() {
		'GET', 'HEAD', 'OPTIONS' { return false }
		else {}
	}
	for ex in opts.excluded_paths {
		if ex == path {
			return false
		}
	}
	return true
}

// csrf_verify_request combines method/exclusion routing with verification.
// Pass the token from the form field or the `X-CSRF-TOKEN` header.
pub fn csrf_verify_request(session Session, method string, path string, submitted string, opts CsrfOptions) bool {
	if !csrf_should_check(method, path, opts) {
		return true
	}
	return csrf_verify(session, submitted)
}

// csrf_rotate discards the current token so the next `csrf_token` call mints
// a fresh one. Call on privilege changes (login/logout) to limit fixation.
pub fn csrf_rotate(mut session Session) {
	session.forget('_csrf')
}
