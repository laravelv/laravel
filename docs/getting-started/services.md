---
title: Services
description: Laravel V guide to Services.
---

# Services

Application services are plain structs built once at startup and read from
the request context — mirroring Laravel Go's `services.New` / `services.From`,
adapted to V (no globals, static types, explicit construction).

## Defining services

Add fields to `services.Services` in `services/` and construct them in
`new()`:

```v
module services

import laravelv.laravel

pub struct Services {
pub:
    stats StatsService
}

pub fn new(app &laravel.Application) Services {
    return Services{
        stats: StatsService{app: app}
    }
}
```

Framework services (`ORM`, `Cache`, `Queue`, ...) stay in the container and
are read through typed `ctx.*` accessors; `Services` is for *your* code
(domain services, API clients, SDK wrappers).

## Reading services in handlers

```v
pub fn tasks_index(mut ctx laravel.Context) veb.Result {
    stats := services.from(ctx).stats
    tasks := ctx.orm().all[models.Task]()
    return ctx.json(tasks)
}
```

`services.from(ctx)` is a typed projection over the explicitly-passed
context — not a lookup. There is nothing to bind, mock, or reset: construct
a `Services` value directly in tests.

## Queued jobs

Jobs are structs whose dependencies travel on the struct, set at dispatch:

```v
mut q := ctx.queue()
q.push(jobs.SendWelcomeEmail{ email: 'a@x.io', cache: ctx.cache() })
```

`handle` never resolves services itself. A missing dependency panics with
a message naming the field and the fix, so miswiring fails fast and loud.

See [Request Lifecycle](lifecycle.md) · [Testing](../digging-deeper/testing.md)
