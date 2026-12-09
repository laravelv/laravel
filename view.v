module laravel

import os

// View renders simple templates from resources/views.
//
// SECURITY: `render` HTML-escapes every value (`{{ key }}`), so caller data
// cannot inject markup by default. Use `render_raw` only for values that are
// already trusted HTML (e.g. a Markdown renderer you control) — never for
// user input.
pub struct View {}

pub fn new_view() View {
	return View{}
}

// escape_html replaces the five HTML-significant characters.
pub fn escape_html(s string) string {
	mut out := s
	// `&` first so entity semicolons introduced below are not re-escaped.
	out = out.replace('&', '&amp;')
	out = out.replace('<', '&lt;')
	out = out.replace('>', '&gt;')
	out = out.replace('"', '&quot;')
	out = out.replace("'", '&#39;')
	return out
}

// render substitutes `{{ key }}` placeholders with HTML-escaped values.
pub fn (v View) render(name string, data map[string]string) string {
	mut escaped := map[string]string{}
	for k, val in data {
		escaped[k] = escape_html(val)
	}
	return v.render_raw(name, escaped)
}

// render_raw substitutes placeholders WITHOUT escaping. Only pass trusted
// HTML fragments; user input must go through `render`.
pub fn (v View) render_raw(name string, data map[string]string) string {
	if name.contains('..') || name.contains('/') || name.contains('\\') {
		return ''
	}
	path := 'resources/views/${name}'
	content := os.read_file(path) or { return '' }
	mut out := content
	for key, val in data {
		out = out.replace('{{ ${key} }}', val)
		out = out.replace('{{${key}}}', val)
		out = out.replace('{{ ${key}}}', val)
		out = out.replace('{{${key} }}', val)
	}
	return out
}
