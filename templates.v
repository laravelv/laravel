module laravel

import os

// Practical server-rendered templates on top of `View.render` (which stays
// the escaped `{{ key }}` substitution primitive).
//
// - Layouts: `render_layout('app', body_html, data)` wraps a page in
//   `resources/views/app.html` containing raw `{{content}}`.
// - Partials: `render_partial('row', data)` renders one include.
// - Collections: `render_each('row', rows)` renders a partial per row.
// - Conditions: `render_conditional('page', data)` honors
//   `{{#if key}}...{{/if}}` blocks (truthy = non-empty value).
//
// Values are HTML-escaped by default in every helper; `View.render_raw`
// remains the explicit trusted-HTML path (used here only for the already
// rendered `{{content}}` slot).

// render_partial renders one template file with escaped values.
pub fn (v View) render_partial(name string, data map[string]string) string {
	return v.render(name, data)
}

// render_each renders a partial once per row and joins the output.
// Useful for table rows, lists, and option sets without a loop syntax.
pub fn (v View) render_each(name string, rows []map[string]string) string {
	mut out := ''
	for row in rows {
		out += v.render(name, row)
	}
	return out
}

// render_layout wraps pre-rendered `body_html` in a layout template. The
// layout receives `{{content}}` RAW (it is already-rendered HTML) plus
// escaped layout data.
pub fn (v View) render_layout(layout string, body_html string, data map[string]string) string {
	mut merged := data.clone()
	merged['content'] = body_html
	if layout.contains('..') || layout.contains('/') || layout.contains('\\') {
		return ''
	}
	path := 'resources/views/${layout}'
	content := os.read_file(path) or { return '' }
	mut out := content
	for key, val in merged {
		shown := if key == 'content' { val } else { escape_html(val) }
		out = out.replace('{{ ${key} }}', shown)
		out = out.replace('{{${key}}}', shown)
		out = out.replace('{{ ${key}}}', shown)
		out = out.replace('{{${key} }}', shown)
	}
	return out
}

// render_conditional renders a template honoring `{{#if key}}...{{/if}}`
// sections (kept when `data[key]` is non-empty, dropped otherwise), then
// substitutes escaped values. Blocks may not nest; unknown keys are falsy.
pub fn (v View) render_conditional(name string, data map[string]string) string {
	if name.contains('..') || name.contains('/') || name.contains('\\') {
		return ''
	}
	path := 'resources/views/${name}'
	mut out := os.read_file(path) or { return '' }
	for key, val in data {
		open1 := '{{#if ${key}}}'
		open2 := '{{#if ${key} }}'
		open3 := '{{#if${key}}}'
		close := '{{/if}}'
		for open in [open1, open2, open3] {
			for {
				start := out.index(open) or { break }
				rest := out[start + open.len..]
				end := rest.index(close) or { break }
				inner := rest[..end]
				kept := if val != '' { inner } else { '' }
				out = out[..start] + kept + rest[end + close.len..]
			}
		}
	}
	// Drop blocks for unknown keys.
	for {
		start := out.index('{{#if') or { break }
		rest := out[start..]
		end := rest.index('{{/if}}') or {
			out = out[..start]
			break
		}
		out = out[..start] + rest[end + '{{/if}}'.len..]
	}
	mut escaped := map[string]string{}
	for k, val in data {
		escaped[k] = escape_html(val)
	}
	return v.render_raw_from(out, escaped)
}

// render_raw_from substitutes escaped values into an already-loaded
// template string (used by `render_conditional` after block processing).
fn (v View) render_raw_from(template string, data map[string]string) string {
	mut out := template
	for key, val in data {
		out = out.replace('{{ ${key} }}', val)
		out = out.replace('{{${key}}}', val)
		out = out.replace('{{ ${key}}}', val)
		out = out.replace('{{${key} }}', val)
	}
	return out
}
