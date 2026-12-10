module laravel

import net.http
import veb
import x.json2

// Inertia server adapter (protocol target: v3).
//
// One handler serves both first visits and Inertia navigations:
//
// ```v
// fn show(mut ctx laravel.Context) veb.Result {
//     mut page := laravel.inertia_page('Users/Index', {
//         'user': json2.Any('amina')
//         'n':    json2.Any(3)
//     }, ctx.req.url)
//     page = page.with_version('abc123')
//     return laravel.inertia_render(mut ctx, page)
// }
// ```
//
// What is implemented (see INERTIA_MATRIX.md at the workspace root for the
// per-item status):
// - `X-Inertia` request detection, `X-Inertia` + `Vary` response headers.
// - Full-page JSON object: component, props (arbitrary JSON), url, version.
// - Asset-version mismatch on GET: 409 + `X-Inertia-Location`.
// - Method-aware redirects: 303 for state-changing methods.
// - External redirects: 409 + `X-Inertia-Location` (no XHR window escape).
// - Partial reloads: `X-Inertia-Partial-Data/Component` (+ `Except`),
//   honored only when the component matches.
// - Validation failures: `inertia_unprocessable` (422 + `{errors}`).
// - Initial HTML document via `inertia_html` (root view, overridable).
//
// What is NOT here: client adapters (use the official React/Vue/Svelte v3
// packages), SSR rendering, deferred/lazy prop executors (props are plain
// values — mark partial-only data with `only`), history encryption.
// These are tracked in WORKSPACE_PROGRESS.md.

// InertiaPage is one page response.
pub struct InertiaPage {
pub:
	component string
	props     map[string]json2.Any
	url       string
	version   string
	// deferred groups prop keys the client fetches on a second request
	// (`X-Inertia-Partial-Data` + component match); merge_props lists keys
	// the client appends to instead of replacing (scroll regions).
	deferred    map[string][]string
	merge_props []string
}

// inertia_page creates a page. Props accept any JSON value via `json2.Any`.
pub fn inertia_page(component string, props map[string]json2.Any, url string) InertiaPage {
	return InertiaPage{
		component: component
		props:     props.clone()
		url:       url
	}
}

// with_version pins the asset version compared against
// `X-Inertia-Version` (manifest hash in real apps).
pub fn (p InertiaPage) with_version(version string) InertiaPage {
	return InertiaPage{
		component:   p.component
		props:       p.props.clone()
		url:         p.url
		version:     version
		deferred:    p.deferred.clone()
		merge_props: p.merge_props.clone()
	}
}

// with_deferred marks prop groups for the deferred second request
// (`{'stats': ['rows', 'total']}`).
pub fn (p InertiaPage) with_deferred(groups map[string][]string) InertiaPage {
	return InertiaPage{
		component:   p.component
		props:       p.props.clone()
		url:         p.url
		version:     p.version
		deferred:    groups.clone()
		merge_props: p.merge_props.clone()
	}
}

// with_merge marks keys the client appends to instead of replacing.
pub fn (p InertiaPage) with_merge(keys []string) InertiaPage {
	return InertiaPage{
		component:   p.component
		props:       p.props.clone()
		url:         p.url
		version:     p.version
		deferred:    p.deferred.clone()
		merge_props: keys.clone()
	}
}

// InertiaShared is the shared-props registry: layout data (current user,
// flash shape, locale) merged into every page. Page-local props win on key
// conflicts. Bind one per app (or per request) and call `share` during
// boot/middleware, `merge` in handlers.
pub struct InertiaShared {
mut:
	shared map[string]json2.Any
}

// new_inertia_shared creates an empty registry.
pub fn new_inertia_shared() InertiaShared {
	return InertiaShared{
		shared: map[string]json2.Any{}
	}
}

// share registers a shared prop.
pub fn (mut s InertiaShared) share(key string, value json2.Any) {
	s.shared[key] = value
}

// merge returns a page carrying shared + page props (page wins).
pub fn (s InertiaShared) merge(page InertiaPage) InertiaPage {
	mut props := s.shared.clone()
	for k, v in page.props {
		props[k] = v
	}
	return InertiaPage{
		component:   page.component
		props:       props
		url:         page.url
		version:     page.version
		deferred:    page.deferred.clone()
		merge_props: page.merge_props.clone()
	}
}

// with_flash merges one-shot session flash (`flash()` + `age_flash()`) as
// the `flash` prop (`{'flash': {'ok': 'saved'}}`, empty object when none).
// Call `age_flash` first so staged messages become visible exactly once.
pub fn (p InertiaPage) with_flash(session Session) InertiaPage {
	mut flash_any := map[string]json2.Any{}
	for k, v in session.values {
		if k.starts_with('_flash.') {
			flash_any[k.all_after('_flash.')] = json2.Any(v)
		}
	}
	mut props := p.props.clone()
	props['flash'] = json2.Any(flash_any)
	return InertiaPage{
		component:   p.component
		props:       props
		url:         p.url
		version:     p.version
		deferred:    p.deferred.clone()
		merge_props: p.merge_props.clone()
	}
}

// is_inertia_request reports `X-Inertia: true` requests.
pub fn is_inertia_request(ctx &Context) bool {
	return ctx.req.header.get_custom('X-Inertia') or { '' } == 'true'
}

// inertia_request_version returns the client's asset version ('' when absent).
pub fn inertia_request_version(ctx &Context) string {
	return ctx.req.header.get_custom('X-Inertia-Version') or { '' }
}

// InertiaPartial is a parsed partial-reload request.
pub struct InertiaPartial {
pub:
	component string
	only      []string
	except    []string
}

// inertia_partial parses partial-reload headers, or none when this is not
// a partial request for any component.
pub fn inertia_partial(ctx &Context) ?InertiaPartial {
	comp := ctx.req.header.get_custom('X-Inertia-Partial-Component') or { '' }
	data := ctx.req.header.get_custom('X-Inertia-Partial-Data') or { '' }
	if comp == '' || data == '' {
		return none
	}
	except := ctx.req.header.get_custom('X-Inertia-Partial-Except') or { '' }
	mut only := []string{}
	for part in data.split(',') {
		p := part.trim_space()
		if p != '' {
			only << p
		}
	}
	mut exc := []string{}
	for part in except.split(',') {
		p := part.trim_space()
		if p != '' {
			exc << p
		}
	}
	return InertiaPartial{comp, only, exc}
}

fn inertia_page_body(page InertiaPage) string {
	mut body := {
		'component': json2.Any(page.component)
		'props':     json2.Any(page.props.clone())
		'url':       json2.Any(page.url)
		'version':   json2.Any(page.version)
	}
	if page.deferred.len > 0 {
		mut groups := map[string]json2.Any{}
		for g, keys in page.deferred {
			mut arr := []json2.Any{}
			for k in keys {
				arr << json2.Any(k)
			}
			groups[g] = json2.Any(arr)
		}
		body['deferredProps'] = json2.Any(groups)
	}
	if page.merge_props.len > 0 {
		mut arr := []json2.Any{}
		for k in page.merge_props {
			arr << json2.Any(k)
		}
		body['mergeProps'] = json2.Any(arr)
	}
	return json2.encode(body, json2.EncoderOptions{})
}

// page_json renders the page object, applying partial filtering when the
// request targets this component. Deferred re-requests arrive as partials
// (`X-Inertia-Partial-Data`), so they flow through the same filter.
pub fn page_json(ctx &Context, page InertiaPage) string {
	mut props := page.props.clone()
	if partial := inertia_partial(ctx) {
		if partial.component == page.component {
			mut filtered := map[string]json2.Any{}
			for k in partial.only {
				if k in props && k !in partial.except {
					filtered[k] = props[k]
				}
			}
			props = filtered.clone()
		}
	}
	return inertia_page_body(InertiaPage{
		component:   page.component
		props:       props
		url:         page.url
		version:     page.version
		deferred:    page.deferred.clone()
		merge_props: page.merge_props.clone()
	})
}

// inertia_render serves the page: JSON for Inertia navigations (with version
// enforcement), the full HTML document for first visits.
pub fn inertia_render(mut ctx Context, page InertiaPage) veb.Result {
	if !is_inertia_request(ctx) {
		ctx.res.header.add_custom('Vary', 'X-Inertia') or {}
		return ctx.send_response_to_client('text/html', inertia_html(page))
	}
	ctx.res.header.add_custom('X-Inertia', 'true') or {}
	ctx.res.header.add_custom('Vary', 'X-Inertia') or {}
	method := ctx.req.method.str().to_upper()
	if method == 'GET' && page.version != '' {
		client_v := inertia_request_version(ctx)
		if client_v != '' && client_v != page.version {
			ctx.res.set_status(.conflict)
			ctx.res.header.add_custom('X-Inertia-Location', page.url) or {}
			return ctx.send_response_to_client('text/plain', 'version mismatch')
		}
	}
	return ctx.send_response_to_client('application/json', page_json(ctx, page))
}

// inertia_redirect redirects Inertia-style: 303 for state-changing methods
// (PUT/PATCH/DELETE/POST), 302 otherwise. Both carry `X-Inertia: true` so
// the client keeps the navigation client-side.
pub fn inertia_redirect(mut ctx Context, url string) veb.Result {
	method := ctx.req.method.str().to_upper()
	status := if method == 'GET' { http.Status.found } else { http.Status.see_other }
	ctx.res.set_status(status)
	ctx.res.header.add(.location, url)
	if is_inertia_request(ctx) {
		ctx.res.header.add_custom('X-Inertia', 'true') or {}
	}
	return ctx.send_response_to_client('text/plain', status.str())
}

// inertia_location forces a full-page visit of an external URL (clients
// cannot XHR across origins): 409 + `X-Inertia-Location`. Plain visits get
// a normal redirect.
pub fn inertia_location(mut ctx Context, url string) veb.Result {
	if !is_inertia_request(ctx) {
		ctx.res.set_status(.found)
		ctx.res.header.add(.location, url)
		return ctx.send_response_to_client('text/plain', 'redirect')
	}
	ctx.res.set_status(.conflict)
	ctx.res.header.add_custom('X-Inertia', 'true') or {}
	ctx.res.header.add_custom('X-Inertia-Location', url) or {}
	return ctx.send_response_to_client('text/plain', 'external redirect')
}

// inertia_unprocessable renders validation failures: 422 + `{errors}` JSON
// for Inertia/XHR callers (redirect-back-with-flash stays the app's choice
// for plain form posts — see `csrf_verify_request`).
pub fn inertia_unprocessable(mut ctx Context, errors map[string]string) veb.Result {
	mut err_any := map[string]json2.Any{}
	for k, v in errors {
		err_any[k] = json2.Any(v)
	}
	body := json2.encode({
		'errors': json2.Any(err_any)
	}, json2.EncoderOptions{})
	ctx.res.set_status(.unprocessable_entity)
	if is_inertia_request(ctx) {
		ctx.res.header.add_custom('X-Inertia', 'true') or {}
	}
	ctx.res.header.add_custom('Vary', 'X-Inertia') or {}
	return ctx.send_response_to_client('application/json', body)
}

// inertia_html renders the initial-visit document. Override the shell by
// serving your own template and embedding `inertia_data_page(page)` inside
// `<div id="app">`.
pub fn inertia_html(page InertiaPage) string {
	return '<!DOCTYPE html>\n<html>\n<head><meta charset="utf-8"><title>${page.component}</title></head>\n<body><div id="app" data-page=\'${page_json_default(page)}\'></div><script type="module" src="/build/app.js"></script></body>\n</html>'
}

// inertia_response is the legacy shorthand (string-only props, no version
// enforcement). Prefer `inertia_render` + `inertia_page(...).with_version(..)`
// for protocol-complete responses. Kept for application compatibility.
pub fn inertia_response(mut ctx Context, component string, props map[string]string, url string) veb.Result {
	mut any_props := map[string]json2.Any{}
	for k, v in props {
		any_props[k] = json2.Any(v)
	}
	return inertia_render(mut ctx, inertia_page(component, any_props, url))
}

// inertia_data_page renders the escaped page JSON for `data-page` embedding.
pub fn inertia_data_page(page InertiaPage) string {
	return inertia_page_body(page).replace("'", '&#39;')
}

fn page_json_default(page InertiaPage) string {
	return inertia_data_page(page)
}
