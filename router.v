module laravel

import veb

// MiddlewareFn runs before a route handler. Return false to stop dispatch.
pub type MiddlewareFn = fn (mut Context) (bool, veb.Result)

// HandlerFn handles an HTTP request.
pub type HandlerFn = fn (mut Context) veb.Result

// Route stores one registered route.
pub struct Route {
pub mut:
	handler HandlerFn = unsafe { nil }
pub:
	method     string
	path       string
	middleware []string
}

// Named routes pair a name with a path template at registration:
//
// ```v
// r.get_named('/posts/:post', posts_show, 'posts.show')
// url := r.url_for('posts.show', {'post': '42'}) // '/posts/42'
// ```
//
// Names live in a shared map on the router (like the exact-match index), so
// they survive router copies. Why methods instead of Go-style chaining
// (`r.get(...).Name(...)`)? V temporaries are immutable: a mutating `.name()`
// on a return value is rejected by the compiler, so the name travels as an
// explicit argument. Same ergonomics, honest about V semantics.
//
// URL lookup is runtime-checked by name — V cannot compare a string map
// against route templates at compile time, so unknown names yield `''`.
// Handler-signature checking, by contrast, IS compile-time: passing a
// function whose type is not `HandlerFn` fails the build.

// Router is Laravel V's runtime router.
@[heap]
pub struct Router {
mut:
	app              &Application = unsafe { nil }
	routes           []Route
	exact            map[string]map[string]int
	route_names      map[string]string
	middleware       map[string]MiddlewareFn
	prefix           string
	group_mw         []string
	fallback_handler HandlerFn = unsafe { nil }
	has_fallback     bool
}

// new_router creates a router bound to an application.
pub fn new_router(app &Application) Router {
	return Router{
		app:         app
		exact:       map[string]map[string]int{}
		route_names: map[string]string{}
		middleware:  map[string]MiddlewareFn{}
	}
}

// register_middleware registers a named middleware.
pub fn (mut r Router) register_middleware(name string, mw MiddlewareFn) {
	r.middleware[name] = mw
}

// use adds global middleware names to future routes (best-effort).
pub fn (mut r Router) use(names []string) {
	r.group_mw = names.clone()
}

// add registers a route.
pub fn (mut r Router) add(method string, path string, handler HandlerFn, middleware []string) {
	full_path := normalize_path(r.prefix + path)
	mut mw := r.group_mw.clone()
	mw << middleware
	r.routes << Route{
		method:     method.to_upper()
		path:       full_path
		handler:    handler
		middleware: mw
	}
	upper := method.to_upper()
	if upper !in r.exact {
		r.exact[upper] = map[string]int{}
	}
	r.exact[upper][full_path] = r.routes.len - 1
}

pub fn (mut r Router) get(path string, handler HandlerFn) {
	r.add('GET', path, handler, []string{})
}

pub fn (mut r Router) post(path string, handler HandlerFn) {
	r.add('POST', path, handler, []string{})
}

pub fn (mut r Router) put(path string, handler HandlerFn) {
	r.add('PUT', path, handler, []string{})
}

pub fn (mut r Router) delete(path string, handler HandlerFn) {
	r.add('DELETE', path, handler, []string{})
}

pub fn (mut r Router) patch(path string, handler HandlerFn) {
	r.add('PATCH', path, handler, []string{})
}

// The *_named variants register the route and bind a name for `url_for` in
// one line. See the Named routes note on `Route` for why the name is an
// argument rather than a chained call.
pub fn (mut r Router) get_named(path string, handler HandlerFn, name string) {
	full := normalize_path(r.prefix + path)
	r.add('GET', path, handler, []string{})
	if name != '' {
		r.route_names[name] = full
	}
}

pub fn (mut r Router) post_named(path string, handler HandlerFn, name string) {
	full := normalize_path(r.prefix + path)
	r.add('POST', path, handler, []string{})
	if name != '' {
		r.route_names[name] = full
	}
}

pub fn (mut r Router) put_named(path string, handler HandlerFn, name string) {
	full := normalize_path(r.prefix + path)
	r.add('PUT', path, handler, []string{})
	if name != '' {
		r.route_names[name] = full
	}
}

pub fn (mut r Router) delete_named(path string, handler HandlerFn, name string) {
	full := normalize_path(r.prefix + path)
	r.add('DELETE', path, handler, []string{})
	if name != '' {
		r.route_names[name] = full
	}
}

pub fn (mut r Router) patch_named(path string, handler HandlerFn, name string) {
	full := normalize_path(r.prefix + path)
	r.add('PATCH', path, handler, []string{})
	if name != '' {
		r.route_names[name] = full
	}
}

// url_for builds a URL from a named route, substituting `:param` segments.
// Unknown names yield `''`. Parameter values are strings; convert ids with
// `.str()` at the call site.
pub fn (r &Router) url_for(name string, params map[string]string) string {
	tmpl := r.route_names[name] or { return '' }
	mut out := tmpl
	for k, v in params {
		out = out.replace(':' + k, v)
	}
	return out
}

// group creates a route group.
pub fn (mut r Router) group(prefix string, cb fn (mut RouterGroup)) {
	mut g := RouterGroup{
		router:     &r
		prefix:     normalize_path(r.prefix + prefix)
		middleware: r.group_mw.clone()
	}
	cb(mut g)
}

// RouterGroup mirrors Laravel route groups.
pub struct RouterGroup {
mut:
	router     &Router
	prefix     string
	middleware []string
}

pub fn (mut g RouterGroup) middleware(name string) {
	g.middleware << name
}

pub fn (mut g RouterGroup) get(path string, handler HandlerFn) {
	g.router.add_with('GET', g.prefix + path, handler, g.middleware)
}

pub fn (mut g RouterGroup) post(path string, handler HandlerFn) {
	g.router.add_with('POST', g.prefix + path, handler, g.middleware)
}

pub fn (mut g RouterGroup) put(path string, handler HandlerFn) {
	g.router.add_with('PUT', g.prefix + path, handler, g.middleware)
}

pub fn (mut g RouterGroup) delete(path string, handler HandlerFn) {
	g.router.add_with('DELETE', g.prefix + path, handler, g.middleware)
}

pub fn (mut g RouterGroup) patch(path string, handler HandlerFn) {
	g.router.add_with('PATCH', g.prefix + path, handler, g.middleware)
}

pub fn (mut g RouterGroup) group(prefix string, cb fn (mut RouterGroup)) {
	mut ng := RouterGroup{
		router:     g.router
		prefix:     normalize_path(g.prefix + prefix)
		middleware: g.middleware.clone()
	}
	cb(mut ng)
}

// add_with registers a route with an explicit full path.
pub fn (mut r Router) add_with(method string, path string, handler HandlerFn, middleware []string) {
	full_path := normalize_path(path)
	r.routes << Route{
		method:     method.to_upper()
		path:       full_path
		handler:    handler
		middleware: middleware.clone()
	}
	upper := method.to_upper()
	if upper !in r.exact {
		r.exact[upper] = map[string]int{}
	}
	r.exact[upper][full_path] = r.routes.len - 1
}

// dispatch resolves and runs a route.
pub fn (mut r Router) dispatch(mut ctx Context) veb.Result {
	method := router_method(ctx.req.method.str(), ctx.req.data)
	path := request_path(ctx.req.url)
	ctx.app = r.app
	if method in r.exact {
		if idx := r.exact[method][path] {
			route := r.routes[idx]
			for name in route.middleware {
				if mw := r.middleware[name] {
					ok, res := mw(mut ctx)
					if !ok {
						return res
					}
				}
			}
			return route.handler(mut ctx)
		}
	}
	mut params := map[string]string{}
	for route in r.routes {
		if route.method != method {
			continue
		}
		params.clear()
		if !match_path_with_params(route.path, path, mut params) {
			continue
		}
		ctx.params = params.clone()
		for name in route.middleware {
			if mw := r.middleware[name] {
				ok, res := mw(mut ctx)
				if !ok {
					return res
				}
			}
		}
		return route.handler(mut ctx)
	}
	if r.has_fallback {
		return r.fallback_handler(mut ctx)
	}
	return ctx.not_found()
}

// App is the veb application wrapper.
pub struct App {
	veb.StaticHandler
pub mut:
	application &Application
	router      Router
}

pub fn new_app(application &Application) App {
	return App{
		application: application
		router:      application.router
	}
}

@['/:path...'; delete; get; patch; post; put]
pub fn (mut app App) handle(mut ctx Context, path string) veb.Result {
	_ = path
	return app.router.dispatch(mut ctx)
}

// Context is the Laravel V request context.
@[heap]
pub struct Context {
	veb.Context
pub mut:
	app    &Application
	user   string
	params map[string]string
}

// param returns a route parameter by name.
pub fn (ctx &Context) param(name string) ?string {
	return ctx.params[name]
}

// Typed service accessors. Handlers and middleware resolve services through
// these — never `app.make[T]()` in app code. The accessors are plain methods
// over the container binding, so they stay compile-time checked (no string
// keys, no runtime type assertions) while the container itself only ever
// appears in composition roots (`bootstrap/`, `commands/`, providers).
//
// ```v
// tasks := ctx.orm().all[models.Task]()
// ```
pub fn (ctx &Context) orm() &ORM {
	return ctx.app.make[ORM]()
}

pub fn (ctx &Context) cache() &Cache {
	return ctx.app.make[Cache]()
}

pub fn (ctx &Context) validator() &Validator {
	return ctx.app.make[Validator]()
}

pub fn (ctx &Context) events() &Events {
	return ctx.app.make[Events]()
}

pub fn (ctx &Context) queue() &Queue {
	return ctx.app.make[Queue]()
}

pub fn (ctx &Context) auth() &Auth {
	return ctx.app.make[Auth]()
}

pub fn (ctx &Context) config() &Config {
	return ctx.app.make[Config]()
}

pub fn (ctx &Context) router() &Router {
	return ctx.app.mut_router()
}

pub fn (r &Router) routes() []Route {
	return r.routes.clone()
}

// helper functions

fn normalize_path(path string) string {
	if path == '' {
		return '/'
	}
	mut p := path
	if !p.starts_with('/') {
		p = '/' + p
	}
	if p.len > 1 && p.ends_with('/') {
		p = p.trim_right('/')
	}
	return p
}

// router_method honors HTML form `_method` overrides: browsers only send
// GET/POST, so `form_open` emits `<input name="_method" value="PUT">` and
// dispatch routes it as PUT. Only PUT/PATCH/DELETE are accepted, and only
// on POST bodies, so plain links and APIs are unaffected.
fn router_method(actual string, body string) string {
	if actual.to_upper() != 'POST' || body == '' {
		return actual
	}
	for pair in body.split('&') {
		kv := pair.split('=')
		if kv.len != 2 {
			continue
		}
		if kv[0].trim_space() == '_method' {
			over := kv[1].trim_space().to_upper()
			if over in ['PUT', 'PATCH', 'DELETE'] {
				return over
			}
		}
	}
	return actual
}

fn request_path(url string) string {
	mut p := url
	idx := p.index('?') or { -1 }
	if idx >= 0 {
		p = p[..idx]
	}
	if p == '' {
		return '/'
	}
	return normalize_path(p)
}

fn match_path_with_params(pattern string, actual string, mut params map[string]string) bool {
	if pattern == actual {
		return true
	}
	if pattern == '/*' || pattern == '/:path...' {
		return true
	}
	ps := pattern.trim('/').split('/')
	actual_parts := actual.trim('/').split('/')
	if pattern.ends_with('...') {
		// wildcard tail
		base_len := ps.len - 1
		if actual_parts.len < base_len {
			return false
		}
		for i in 0 .. base_len {
			pseg := ps[i]
			aseg := safe_segment(actual_parts, i)
			if !segment_matches(pseg, aseg) {
				return false
			}
			if pseg.starts_with(':') {
				params[pseg.trim_left(':')] = aseg
			}
		}
		if ps.len > 0 {
			tail_seg := ps[ps.len - 1]
			if tail_seg.starts_with(':') {
				param_name := tail_seg.all_before('.').trim_left(':')
				mut tail_parts := []string{}
				for i in base_len .. actual_parts.len {
					tail_parts << actual_parts[i]
				}
				params[param_name] = tail_parts.join('/')
			}
		}
		return true
	}
	if ps.len != actual_parts.len {
		return false
	}
	for i in 0 .. ps.len {
		if !segment_matches(ps[i], actual_parts[i]) {
			return false
		}
		if ps[i].starts_with(':') {
			params[ps[i].trim_left(':')] = actual_parts[i]
		}
	}
	return true
}

fn segment_matches(pattern string, actual string) bool {
	if pattern.starts_with(':') {
		return true
	}
	return pattern == actual
}

fn safe_segment(parts []string, idx int) string {
	if idx < parts.len {
		return parts[idx]
	}
	return ''
}
