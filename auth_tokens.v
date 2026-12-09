module laravel

import encoding.base64
import crypto.rand
import crypto.sha256
import time

// One-time token helpers (password resets, email verification, "remember
// me").
//
// SECURITY model: tokens are 32 crypto-random bytes (`pr_`/`ev_`/`rm_`
// prefixed). Only the sha256 digest is kept in the store, so a memory or
// database dump does not yield usable tokens. Tokens carry an expiry, are
// single-use via `consume`/`forget`, and verification reveals nothing about
// why a token failed. These stores are in-memory (single-process); for
// multi-instance deployments back them with a shared store — see SECURITY.md.
// The pre-0.6 predictable `reset.<user>.<unix>.<counter>` format is rejected.
fn random_token(prefix string) string {
	mut buf := []u8{len: 32}
	rand.read(mut buf) or { return '' }
	return prefix + base64.url_encode(buf)
}

fn token_digest(token string) string {
	return base64.encode(sha256.sum(token.bytes()))
}

// ResetEntry is a password-reset token with expiry.
struct ResetEntry {
	user       string
	expires_at i64
}

// PasswordResets issues single-use, expiring reset tokens.
pub struct PasswordResets {
mut:
	tokens map[string]ResetEntry
	ttl    int
}

// new_password_resets creates a store with a TTL in seconds (default 3600).
pub fn new_password_resets(ttl_seconds int) PasswordResets {
	mut ttl := ttl_seconds
	if ttl <= 0 {
		ttl = 3600
	}
	return PasswordResets{
		tokens: map[string]ResetEntry{}
		ttl:    ttl
	}
}

// issue creates a random single-use token for user. Returns '' when the
// CSPRNG fails (fail closed — '' never verifies).
pub fn (mut p PasswordResets) issue(user string) string {
	if user == '' {
		return ''
	}
	token := random_token('pr_')
	if token == '' {
		return ''
	}
	p.tokens[token_digest(token)] = ResetEntry{user, time.now().unix() + p.ttl}
	return token
}

// verify returns the user when the token is live, else none.
pub fn (p PasswordResets) verify(token string) ?string {
	if !token.starts_with('pr_') {
		return none
	}
	entry := p.tokens[token_digest(token)] or { return none }
	if time.now().unix() > entry.expires_at {
		return none
	}
	if entry.user == '' {
		return none
	}
	return entry.user
}

// consume verifies then invalidates the token (single-use).
pub fn (mut p PasswordResets) consume(token string) ?string {
	user := p.verify(token) or { return none }
	p.tokens.delete(token_digest(token))
	return user
}

// VerifyEntry backs email verification with the same semantics.
struct VerifyEntry {
	user       string
	expires_at i64
}

// EmailVerifier issues expiring email-verification tokens.
pub struct EmailVerifier {
mut:
	tokens map[string]VerifyEntry
	ttl    int
}

// new_email_verifier creates a verifier with a TTL (default 86400).
pub fn new_email_verifier(ttl_seconds int) EmailVerifier {
	mut ttl := ttl_seconds
	if ttl <= 0 {
		ttl = 86400
	}
	return EmailVerifier{
		tokens: map[string]VerifyEntry{}
		ttl:    ttl
	}
}

// issue creates a random verification token.
pub fn (mut e EmailVerifier) issue(user string) string {
	if user == '' {
		return ''
	}
	token := random_token('ev_')
	if token == '' {
		return ''
	}
	e.tokens[token_digest(token)] = VerifyEntry{user, time.now().unix() + e.ttl}
	return token
}

// verify returns the user when live, else none.
pub fn (e EmailVerifier) verify(token string) ?string {
	if !token.starts_with('ev_') {
		return none
	}
	entry := e.tokens[token_digest(token)] or { return none }
	if time.now().unix() > entry.expires_at {
		return none
	}
	if entry.user == '' {
		return none
	}
	return entry.user
}

// consume verifies then invalidates.
pub fn (mut e EmailVerifier) consume(token string) ?string {
	user := e.verify(token) or { return none }
	e.tokens.delete(token_digest(token))
	return user
}

// RememberEntry is a long-lived login token with expiry.
struct RememberEntry {
	user       string
	expires_at i64
}

// RememberMe issues 30-day "remember me" tokens.
pub struct RememberMe {
mut:
	tokens map[string]RememberEntry
}

// new_remember_me creates an empty remember-me store.
pub fn new_remember_me() RememberMe {
	return RememberMe{
		tokens: map[string]RememberEntry{}
	}
}

// issue creates a random token valid for 30 days.
pub fn (mut r RememberMe) issue(user string) string {
	if user == '' {
		return ''
	}
	token := random_token('rm_')
	if token == '' {
		return ''
	}
	r.tokens[token_digest(token)] = RememberEntry{user, time.now().unix() + 30 * 86400}
	return token
}

// verify returns the user when live.
pub fn (r RememberMe) verify(token string) ?string {
	if !token.starts_with('rm_') {
		return none
	}
	entry := r.tokens[token_digest(token)] or { return none }
	if time.now().unix() > entry.expires_at {
		return none
	}
	return entry.user
}

// forget invalidates a token.
pub fn (mut r RememberMe) forget(token string) {
	r.tokens.delete(token_digest(token))
}
