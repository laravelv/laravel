module laravel

import encoding.base64
import crypto.hmac
import crypto.rand
import crypto.sha256
import crypto.bcrypt
import os
import time

// Auth provides token authentication, password hashing, and session login
// helpers.
//
// Access tokens are versioned HMAC-SHA256 signed tokens:
//
// ```text
// v1.<base64url(user)>.<exp_unix>.<base64url(nonce)>.<base64url(sig)>
// ```
//
// where `sig = HMAC-SHA256(secret, "v1.<user>.<exp>.<nonce>.<issuer>.<audience>")`.
// Verification is constant-time, checks expiry plus issuer/audience when
// configured, and fails closed when no secret is set.
//
// SECURITY: every `Auth` needs a persistent, high-entropy secret in
// production. `new_auth()` generates a random per-process secret (tokens do
// not survive restarts); services that must accept tokens across restarts or
// across instances must use `new_auth_with_secret()` (or
// `new_auth_from_env()`) with the SAME secret on every instance, and rotate
// with `rotate_secret`. The pre-0.6 `payload.signature` format
// where the payload is the username and the signature used a hard-coded
// static secret with no expiry) is REJECTED by `verify_token` —
// see SECURITY.md for the migration note.
pub struct Auth {
mut:
	secret      string
	old_secret  string
	issuer      string
	audience    string
	ttl_seconds int = 3600
	refresh     map[string]RefreshEntry
}

// RefreshEntry is one opaque refresh token (keyed by its sha256 digest).
struct RefreshEntry {
	user       string
	expires_at i64
}

// default_access_ttl is the lifetime of `issue_token` output in seconds.
const default_access_ttl = 3600

// refresh_ttl is the lifetime of opaque refresh tokens (30 days).
const refresh_ttl = 30 * 86400

// random_secret generates 32 crypto-random bytes encoded for storage.
fn random_secret() string {
	mut buf := []u8{len: 32}
	rand.read(mut buf) or { return '' }
	return base64.url_encode(buf)
}

// new_auth creates an Auth with a fresh random per-process secret and default
// issuer/audience (empty = not checked). Tokens verify within this process.
// For persistent or multi-instance deployments use `new_auth_with_secret`.
pub fn new_auth() Auth {
	return Auth{
		secret:  random_secret()
		refresh: map[string]RefreshEntry{}
	}
}

// new_auth_with_secret creates an Auth with an explicit persistent secret.
// `ttl_seconds <= 0` selects the default (3600). Empty issuer/audience
// disables that check; set both in production when tokens cross a boundary.
pub fn new_auth_with_secret(secret string, issuer string, audience string, ttl_seconds int) Auth {
	mut ttl := ttl_seconds
	if ttl <= 0 {
		ttl = default_access_ttl
	}
	return Auth{
		secret:      secret
		issuer:      issuer
		audience:    audience
		ttl_seconds: ttl
		refresh:     map[string]RefreshEntry{}
	}
}

// new_auth_from_env builds an Auth from `LARAVEL_V_AUTH_SECRET`
// (`LARAVEL_V_AUTH_ISSUER`, `LARAVEL_V_AUTH_AUDIENCE`, `LARAVEL_V_AUTH_TTL`
// optional). When the secret variable is unset a random per-process secret is
// used and tokens do not survive restarts — pass `required=true` to fail
// instead of falling back.
pub fn new_auth_from_env(required bool) !Auth {
	// NOTE: `os.getenv` is read here (composition root only), never per request.
	secret := os.getenv('LARAVEL_V_AUTH_SECRET')
	if secret == '' {
		if required {
			return error('auth: LARAVEL_V_AUTH_SECRET is not set')
		}
		return new_auth()
	}
	return new_auth_with_secret(secret, os.getenv('LARAVEL_V_AUTH_ISSUER'), os.getenv('LARAVEL_V_AUTH_AUDIENCE'),
		os.getenv('LARAVEL_V_AUTH_TTL').int())
}

// rotate_secret moves the current secret to the previous-secret slot and
// installs `new_secret`. Tokens signed with the previous secret keep
// verifying until the next rotation (single-step rotation window).
pub fn (mut a Auth) rotate_secret(new_secret string) {
	a.old_secret = a.secret
	a.secret = new_secret
}

// has_secret reports whether token issue/verify can operate.
pub fn (a Auth) has_secret() bool {
	return a.secret != ''
}

// check_token reports whether the token verifies.
pub fn (a Auth) check_token(token string) bool {
	return a.verify_token(token) != none
}

// user_from_token returns the subject when the token verifies, else none.
pub fn (a Auth) user_from_token(token string) ?string {
	return a.verify_token(token)
}

// issue_token creates a signed access token valid for the default TTL.
// Returns '' when no secret is configured (fail closed — '' never verifies).
pub fn (a Auth) issue_token(user string) string {
	return a.issue_token_with_ttl(user, a.ttl_seconds)
}

// issue_token_with_ttl creates a signed access token valid for `ttl` seconds.
// `ttl == 0` selects the default; negative values produce already-expired
// tokens (useful in tests).
pub fn (a Auth) issue_token_with_ttl(user string, ttl_seconds int) string {
	if a.secret == '' || user == '' {
		return ''
	}
	mut ttl := ttl_seconds
	if ttl == 0 {
		ttl = default_access_ttl
	}
	exp := time.now().unix() + ttl
	mut nonce := []u8{len: 16}
	rand.read(mut nonce) or { return '' }
	ub := base64.url_encode_str(user)
	nb := base64.url_encode(nonce)
	body := 'v1.${ub}.${exp}.${nb}'
	mac := hmac.new(a.secret.bytes(), '${body}.${a.issuer}.${a.audience}'.bytes(), sha256.sum,
		sha256.block_size)
	return '${body}.${base64.url_encode(mac)}'
}

// verify_token checks version, structure, signature (constant-time, current
// then previous secret), expiry, and issuer/audience. Any failure returns
// none without distinguishing the cause (no user-enumeration oracle).
pub fn (a Auth) verify_token(token string) ?string {
	if a.secret == '' {
		return none
	}
	parts := token.split('.')
	if parts.len != 5 || parts[0] != 'v1' {
		return none
	}
	ub := parts[1]
	exp := parts[2].i64()
	nonce := parts[3]
	sig := base64.url_decode(parts[4])
	if ub == '' || nonce == '' || sig.len == 0 {
		return none
	}
	if exp <= 0 || time.now().unix() > exp {
		return none
	}
	body := 'v1.${ub}.${exp}.${nonce}'
	msg := '${body}.${a.issuer}.${a.audience}'
	expected := hmac.new(a.secret.bytes(), msg.bytes(), sha256.sum, sha256.block_size)
	mut ok := hmac.equal(sig, expected)
	if !ok && a.old_secret != '' {
		prev := hmac.new(a.old_secret.bytes(), msg.bytes(), sha256.sum, sha256.block_size)
		ok = hmac.equal(sig, prev)
	}
	if !ok {
		return none
	}
	user := base64.url_decode_str(ub)
	if user == '' {
		return none
	}
	return user
}

// refresh_key identifies a refresh token by its digest (the raw token is
// never stored, so a store dump does not yield usable tokens).
fn refresh_key(token string) string {
	return base64.encode(sha256.sum(token.bytes()))
}

// issue_refresh_token creates a single-use opaque refresh token for `user`
// (30-day TTL). The raw value is returned once and only its digest is kept.
pub fn (mut a Auth) issue_refresh_token(user string) string {
	if user == '' {
		return ''
	}
	mut raw := []u8{len: 32}
	rand.read(mut raw) or { return '' }
	token := 'lr_' + base64.url_encode(raw)
	a.refresh[refresh_key(token)] = RefreshEntry{user, time.now().unix() + refresh_ttl}
	return token
}

// verify_refresh_token reports the owner of a live refresh token without
// consuming it.
pub fn (a Auth) verify_refresh_token(token string) ?string {
	if !token.starts_with('lr_') {
		return none
	}
	entry := a.refresh[refresh_key(token)] or { return none }
	if time.now().unix() > entry.expires_at {
		return none
	}
	if entry.user == '' {
		return none
	}
	return entry.user
}

// refresh rotates a refresh token: the presented token is consumed
// (single-use — a concurrent second use fails) and a fresh signed access
// token is returned.
pub fn (mut a Auth) refresh(refresh_token string) ?string {
	user := a.verify_refresh_token(refresh_token) or { return none }
	a.refresh.delete(refresh_key(refresh_token))
	return a.issue_token(user)
}

// revoke_refresh_token invalidates one refresh token.
pub fn (mut a Auth) revoke_refresh_token(token string) {
	a.refresh.delete(refresh_key(token))
}

// revoke_user_tokens invalidates every refresh token for `user`.
pub fn (mut a Auth) revoke_user_tokens(user string) {
	for k, e in a.refresh {
		if e.user == user {
			a.refresh.delete(k)
		}
	}
}

// prune_expired_refresh_tokens drops expired refresh entries. Call from the
// scheduler (e.g. daily) to bound memory.
pub fn (mut a Auth) prune_expired_refresh_tokens() int {
	now := time.now().unix()
	mut n := 0
	for k, e in a.refresh {
		if now > e.expires_at {
			a.refresh.delete(k)
			n++
		}
	}
	return n
}

// login records the user in the session. Call `session.regenerate_id`-style
// rotation where the session store supports it to prevent fixation (see
// SECURITY.md); the bundled in-memory Session has no id yet.
pub fn (a Auth) login(mut session Session, user string) {
	session.put('user', user)
	session.put('auth', 'true')
}

// logout clears the login markers.
pub fn (a Auth) logout(mut session Session) {
	session.forget('user')
	session.forget('auth')
}

// user returns the logged-in user from the session, else none.
pub fn (a Auth) user(session Session) ?string {
	if session.get('auth') or { '' } != 'true' {
		return none
	}
	return session.get('user')
}

// hash_password hashes with bcrypt (cost 10).
pub fn (a Auth) hash_password(password string) !string {
	return bcrypt.generate_from_password(password.bytes(), 10)
}

// check_password compares a password against a bcrypt hash. Mismatch and
// malformed hashes both return false (no error oracle).
pub fn (a Auth) check_password(password string, hash string) bool {
	bcrypt.compare_hash_and_password(password.bytes(), hash.bytes()) or { return false }
	return true
}

// Gate stores simple authorization callbacks.
pub struct Gate {
mut:
	policies map[string]fn (&Application, string) bool
}

pub fn new_gate() Gate {
	return Gate{
		policies: map[string]fn (&Application, string) bool{}
	}
}

pub fn (mut g Gate) define(name string, policy fn (&Application, string) bool) {
	g.policies[name] = policy
}

pub fn (g Gate) allows(app &Application, name string, user string) bool {
	if policy := g.policies[name] {
		return policy(app, user)
	}
	return false
}

pub fn (g Gate) deny(app &Application, name string, user string) bool {
	return !g.allows(app, name, user)
}

pub fn (g Gate) authorize(app &Application, name string, user string) ! {
	if !g.allows(app, name, user) {
		return error('gate: unauthorized')
	}
}

pub fn (mut g Gate) policy(name string, cb fn (&Application, string) bool) {
	g.define(name, cb)
}
