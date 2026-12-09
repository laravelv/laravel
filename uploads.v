module laravel

import crypto.rand
import encoding.base64
import time

// Uploaded-file storage for Inertia (multipart) and classic form posts.
//
// Transport note: the pinned veb exposes no public multipart-file accessor,
// so handlers receive file bytes from their own parsing (raw body, base64
// data-URL fields, or a proxy that terminates multipart) and pass them
// here. What this file guarantees: untrusted filenames can never escape
// the destination, oversized payloads are rejected before touching disk,
// and S3 keys are jailed the same way as local paths.
//
// Inertia flow: POST multipart with `X-Inertia: true` (the adapter does
// this automatically for `File` values, with `X-Inertia-Version` and
// progress events on the client). Validate on the backend
// (`inertia_unprocessable` on failure), then:
//
// ```v
// key := laravel.store_upload(mut fs, filename, bytes, 10 * 1024 * 1024)!
// ```

// safe_upload_name reduces an untrusted filename to a bare, jailed name:
// only the final path component, no separators, no empties, capped length.
pub fn safe_upload_name(name string) !string {
	mut base := name.replace('\\', '/')
	if idx := base.last_index('/') {
		base = base[idx + 1..]
	}
	base = base.trim_space().trim('.')
	if base == '' || base == '.' || base == '..' {
		return error('upload: invalid filename')
	}
	if base.len > 128 {
		ext := if base.contains('.') { '.' + base.all_after_last('.') } else { '' }
		stem := base.all_before_last('.')
		keep := if 128 - ext.len > 0 { 128 - ext.len } else { 0 }
		base = stem[..keep] + ext
	}
	for ch in base {
		safe := (ch >= `a` && ch <= `z`) || (ch >= `A` && ch <= `Z`) || (ch >= `0` && ch <= `9`) || ch == `.` || ch == `-` || ch == `_`
		if !safe {
			return error('upload: unsafe filename character')
		}
	}
	return base
}

// store_upload writes bytes under `dir/name` after name + size validation.
// Returns the stored relative key. `max_bytes <= 0` rejects everything.
pub fn store_upload(mut fs Filesystem, filename string, data string, max_bytes int) !string {
	if max_bytes <= 0 {
		return error('upload: max_bytes must be positive')
	}
	if data.len > max_bytes {
		return error('upload: file too large')
	}
	safe := safe_upload_name(filename)!
	stamp := unique_upload_stamp()
	key := '${stamp}_${safe}'
	fs.put(key, data)!
	return key
}

// store_upload_s3 is the S3 twin: same validation, object-key result.
pub fn store_upload_s3(mut s3 S3Filesystem, filename string, data string, max_bytes int) !string {
	if max_bytes <= 0 {
		return error('upload: max_bytes must be positive')
	}
	if data.len > max_bytes {
		return error('upload: file too large')
	}
	safe := safe_upload_name(filename)!
	key := 'uploads/${unique_upload_stamp()}_${safe}'
	s3.put(key, data)!
	return key
}

fn unique_upload_stamp() string {
	mut buf := []u8{len: 8}
	rand.read(mut buf) or { return time.now().unix().str() }
	return '${time.now().unix()}_${base64.url_encode(buf)}'
}
