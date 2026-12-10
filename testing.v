module laravel

import net.http

// test_request dispatches a request through the application router without
// starting a network listener. It builds a Context directly (no veb test
// server needed), so HTTP tests stay fast and deterministic.
pub fn test_request(app &Application, method string, url string, data string) !&Context {
	return test_request_with_headers(app, method, url, data, map[string]string{})
}

// test_request_with_headers is test_request plus custom request headers
// (e.g. `{'Authorization': 'Bearer <token>'}`).
pub fn test_request_with_headers(app &Application, method string, url string, data string, headers map[string]string) !&Context {
	mut ctx := &Context{
		app: app
	}
	ctx.req = http.Request{
		method: http.method_from_str(method)
		url:    url
		data:   data
	}
	// veb normally fills query from the URL; tests dispatch without veb, so
	// parse it here for handlers that read ctx.query.
	if query := url.all_after('?') {
		if query != url && query != '' {
			for pair in query.split('&') {
				parts := pair.split('=')
				if parts.len == 2 {
					ctx.query[parts[0]] = parts[1]
				}
			}
		}
	}
	for k, v in headers {
		ctx.req.header.add_custom(k, v) or {}
	}
	mut router := app.mut_router()
	router.dispatch(mut ctx)
	return ctx
}
