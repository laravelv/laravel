---
title: Routing
description: Laravel V guide to Routing.
---

# Routing

Define routes in `routes/web.v` (browser), `routes/api.v` (stateless JSON),
`routes/channels.v` (broadcasting auth). Each file is one function receiving
the router and the config — mirroring Laravel Go's `func Web(route
*routing.Router, cfg *config.Config)`:

```v
// routes/web.v
module routes

import laravelv.laravel
import handlers.task
import handlers.welcome

pub fn web(mut r &laravel.Router, cfg &laravel.Config) {
    _ = cfg
    r.get('/', welcome.show)
    r.get_named('/tasks', task.index, 'tasks.index')
    r.post('/tasks', task.store)
}
```

The router and config are constructed once by `bootstrap.options()` and
passed in (`laravel.build_app`); route files never touch the container.
`&Router` (not a value) is deliberate: `Router` is `@[heap]` and grows its
route table as files register, so a value copy would silently drop appends.

The router dispatches through a `veb` catch-all handler.

## Basic Routes

```v
r.get('/tasks', handler)
r.post('/tasks', handler)
r.put('/tasks/:id', handler)
r.patch('/tasks/:id', handler)
r.delete('/tasks/:id', handler)
```

Handlers are `HandlerFn`: `fn (mut ctx laravel.Context) veb.Result`. Plain
module functions qualify directly, and a mismatched signature fails the
build at the route line — compile-time checked, unlike string-based routing:

```v
r.get('/tasks', task.index)
r.post('/tasks', task.store)
```

For explicit method lists or middleware, use `add`:

```v
r.add('GET', '/health', health_handler, []string{})
r.add('POST', '/secure', secure_handler, ['auth'])
```

> [!NOTE]
> Paths are normalized: a missing leading `/` is added, and a trailing `/` (except root) is stripped.

## Route Parameters

Segments starting with `:` are named parameters:

```v
r.get('/tasks/:id', fn (mut ctx laravel.Context) veb.Result {
    id := ctx.param('id')
    return ctx.text('task ${id}')
})
```

A trailing `:name...` captures the rest of the path:

```v
r.get('/files/:path...', file_handler)
// /files/a/b/c → ctx.param('path') == 'a/b/c'
```

Query strings are stripped before matching and remain available via `veb.Context`.

## Named Routes and URL Generation

Name a route with a `*_named` variant, then build URLs with `url_for`
(no string concatenation in handlers and views):

```v
r.get_named('/posts/:post', task.show, 'posts.show')
r.post_named('/posts', task.store, 'posts.store')

url := r.url_for('posts.show', {'post': '42'}) // '/posts/42'
```

Unknown names yield `''`; pass ids as strings (`.str()`). Names are
runtime-checked strings — V cannot compare a parameter map against route
templates at compile time, so prefer the `*_named` call sitting next to the
route over distant string literals.

Why `get_named(path, handler, name)` instead of Go-style chaining
(`r.get(...).Name(...)`)? V temporaries are immutable: a mutating `.name()`
on a return value is rejected by the compiler, so the name travels as an
explicit argument. Same one-liner, honest about V semantics.

## Route Groups

Groups share a prefix and middleware. They nest, with children inheriting both:

```v
r.group('/admin', fn (mut g laravel.RouterGroup) {
    g.middleware('auth')
    g.get('/tasks', task.index)
    g.group('/v1', fn (mut v1 laravel.RouterGroup) {
        v1.get('/stats', stats_handler) // → /admin/v1/stats
    })
})
```

`RouterGroup` supports `get`, `post`, `put`, `patch`, `delete`, `middleware(name)`, and nested `group()`.

## Global Middleware

`use()` sets middleware names applied to subsequently registered routes:

```v
r.use(['log'])
r.get('/a', a_handler) // has 'log'
```

Prefer group middleware for scoped behavior; see [Middleware](middleware.md).

## Listing Routes

```v
mut r := app.mut_router()
for route in r.routes() {
    println('${route.method} ${route.path}')
}
```

## Resource Routes

Prefer explicit routes (five lines read better than one magic call, and each
line can carry its own name):

```v
r.get_named('/tasks', task.index, 'tasks.index')
r.post('/tasks', task.store)
r.get_named('/tasks/:id', task.show, 'tasks.show')
r.put('/tasks/:id', task.update)
r.patch('/tasks/:id', task.update)
r.delete('/tasks/:id', task.destroy)
```

`r.resource(path, index, show, store, update, destroy)` remains for
scaffolds: it registers exactly the table above (without names). Handlers
are passed explicitly as values; on stock V 0.5.3 pass bound method values
directly as call arguments (storing them in variables mis-compiles).

Web, API, and channel routes live in separate files mirroring Laravel Go:
`routes/web.v` (browser), `routes/api.v` (stateless `/api/*`),
`routes/channels.v` (broadcasting auth). `bootstrap.boot()` calls all three
directly (plus the `/up` health route); the router and config arrive as
explicit parameters.

## Fallback Routes

`fallback()` handles requests that match no route. Without it, unmatched
requests get a 404. Use the framework helper — no closure, no `veb` import:

```v
r.fallback(laravel.not_found_handler)
```

## OpenAPI Generation

`routes()` feeds directly into OpenAPI generation — see [OpenAPI](../the-basics/responses.md#openapi-generation).

```v
mut r := app.mut_router()
json := laravel.openapi_json('Tasks API', r.routes())
```

Next: [Middleware](middleware.md) · [Controllers](controllers.md) · [Requests & Responses](../the-basics/requests.md)
