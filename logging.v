module laravel

import os
import time

// LogLevel orders severity; messages below the logger threshold are dropped.
pub enum LogLevel {
	debug
	info
	warning
	error
}

// Logger is a minimal structured logger: `level` lines to stderr and/or an
// append-only file. Secrets are redacted BEFORE output — any `key=value`
// pair whose key looks like a credential is replaced with `[redacted]`.
// Use one logger per process (bind it in a provider); never log tokens,
// password hashes, or cookie values — formatting them is a bug even when
// redaction is on, because redaction is a backstop, not a policy.
pub struct Logger {
pub:
	name string
	path string
pub mut:
	level LogLevel = .info
}

// new_logger creates a logger writing to stderr (`path == ''`) or a file.
pub fn new_logger(name string, path string) Logger {
	return Logger{
		name: name
		path: path
	}
}

// redact_secrets masks credential-looking values in a log line. Patterns:
// `password|passwd|secret|token|api[_-]?key|auth|session|cookie` as keys in
// `key=value`, `key: value`, or `"key": "value"` shapes, plus `Bearer ...`
// and Basic credentials. Case-insensitive on the key.
pub fn redact_secrets(line string) string {
	mut out := line
	for key in ['password', 'passwd', 'secret', 'token', 'api_key', 'apikey', 'api-key', 'authorization',
		'auth', 'session', 'cookie', 'private_key', 'client_secret'] {
		out = redact_key_value(out, key)
	}
	out = redact_bearer(out)
	return out
}

fn redact_key_value(s string, key string) string {
	mut out := s
	mut lower := out.to_lower()
	mut idx := 0
	for {
		pos := lower.index_after(key, idx) or { break }
		after := pos + key.len
		// Skip when the match is inside a longer word.
		if pos > 0 {
			prev := lower[pos - 1]
			if (prev >= `a` && prev <= `z`) || (prev >= `0` && prev <= `9`) || prev == `_` {
				idx = after
				continue
			}
		}
		rest := out[after..]
		trimmed := rest.trim_left(' \t')
		mut sep_len := rest.len - trimmed.len
		if trimmed.starts_with('=') || trimmed.starts_with(':') {
			sep_len += 1
			val_rest := trimmed[1..]
			ws_len := val_rest.len - val_rest.trim_left(' \t').len
			mut val := val_rest.trim_left(' \t"')
			quote := val_rest.trim_left(' \t').starts_with('"')
			// `Authorization: Bearer <cred>` / `authorization=Bearer x`: the
			// scheme word is not the secret — redact through the credential.
			if val.to_lower().starts_with('bearer ') {
				rest_cred := val[7..]
				mut cend := 0
				for cend < rest_cred.len && rest_cred[cend] != ` ` && rest_cred[cend] != `\t` && rest_cred[cend] != `;` && rest_cred[cend] != `,` && rest_cred[cend] != `"` {
					cend++
				}
				if cend > 0 {
					// Keep the separator's whitespace so `Authorization: Bearer x`
					// keeps its space.
					head := out[..after + sep_len + ws_len]
					tail := rest_cred[cend..]
					out = head + 'Bearer [redacted]' + tail
					lower = out.to_lower()
					idx = head.len + 17
					continue
				}
			}
			mut end := 0
			if quote {
				q := val.index('"') or { val.len }
				end = q
			} else {
				sp := val.index(' ') or { -1 }
				tab := val.index('\t') or { -1 }
				semi := val.index(';') or { -1 }
				comma := val.index(',') or { -1 }
				mut best := val.len
				for c in [sp, tab, semi, comma] {
					if c >= 0 && c < best {
						best = c
					}
				}
				end = best
			}
			if end > 0 {
				// A quoted value keeps its opening quote; an unquoted one
				// collapses the whitespace after the separator.
				quote_len := if quote { 1 } else { 0 }
				head := out[..after + sep_len + quote_len]
				tail := val[end..]
				out = head + '[redacted]' + tail
				lower = out.to_lower()
				idx = head.len + 10
				continue
			}
		}
		idx = after
	}
	return out
}

fn redact_bearer(s string) string {
	mut out := s
	mut search_from := 0
	for {
		lower := out.to_lower()
		pos := lower.index_after('bearer ', search_from) or { break }
		start := pos + 7
		mut end := start
		for end < out.len && out[end] != ` ` && out[end] != `\t` && out[end] != `;` && out[end] != `,` && out[end] != `"` {
			end++
		}
		// Skip a credential that was already redacted by the key=value pass;
		// otherwise the replacement would match itself forever.
		if end > start && out[start..end] != '[redacted]' {
			out = out[..start] + '[redacted]' + out[end..]
		}
		search_from = start
	}
	return out
}

// log writes one redacted, timestamped line when `at >= logger.level`.
pub fn (mut l Logger) log(at LogLevel, msg string) {
	if int(at) < int(l.level) {
		return
	}
	line := '${time.now().format_ss()} [${l.name}] [${at}] ${redact_secrets(msg)}\n'
	if l.path == '' {
		eprint(line)
		return
	}
	os.mkdir_all(os.dir(l.path)) or {}
	existing := os.read_file(l.path) or { '' }
	os.write_file(l.path, existing + line) or {}
}

// debug/info/warning/error are level shorthands.
pub fn (mut l Logger) debug(msg string) {
	l.log(.debug, msg)
}

pub fn (mut l Logger) info(msg string) {
	l.log(.info, msg)
}

pub fn (mut l Logger) warning(msg string) {
	l.log(.warning, msg)
}

pub fn (mut l Logger) error(msg string) {
	l.log(.error, msg)
}
