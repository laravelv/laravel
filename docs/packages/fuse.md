---
title: Fuse (Circuit Breaker)
description: Protect queue workers from cascading failures with Fuse circuit breakers.
---

# Fuse (Circuit Breaker)

Fuse protects queue jobs that call an external service. After enough failures
the circuit opens: jobs for that service are released back onto the queue in
milliseconds instead of each waiting out a timeout. A single probe tests
recovery, and a success closes the circuit.

Ported from [harris21/laravel-fuse](https://github.com/harris21/laravel-fuse)
and its [Go port](https://github.com/harris21/laravel-fuse-go).

## Configuration

Fuse reads `FUSE_*` environment variables and per-service settings:

```v ignore
// providers/fuse_provider.v
pub fn (p FuseProvider) register(mut app laravel.Application) {
    mut cfg := laravel.load_config_from_env()
    cfg.services['stripe'] = laravel.ServiceConfig{
        threshold:       50   // failure percentage that trips
        timeout_seconds: 30   // stay open this long
        min_requests:    5    // attempts before evaluating
        release_seconds: 15   // job delay while open
    }
    app.bind[laravel.Fuse](laravel.new_fuse(cfg, laravel.new_memory_store()) or { panic(err) })
}
```

| Setting | Default | Environment |
| --- | --- | --- |
| `enabled` | `true` | `FUSE_ENABLED` |
| `default_threshold` | 50% | |
| `default_timeout` | 60s | |
| `default_min_requests` | 10 | |
| `default_release` | 10s | |
| `default_probe_lock_ttl` | 65s | |
| `default_window` | 60s | |
| `cache_prefix` | `fuse` | `FUSE_CACHE_PREFIX` |
| `timezone` | server time | `FUSE_TIMEZONE` |
| `status_page.enabled` | `false` | `FUSE_STATUS_PAGE_ENABLED` |
| `status_page.prefix` | `fuse` | `FUSE_STATUS_PAGE_PREFIX` |

A `{prefix}:enabled` cache entry overrides `enabled` at runtime (kill switch).

`MemoryStore` is single-process. When several workers run, use Redis (atomic)
or a shared file cache (one host only, non-atomic):

```v ignore
mut cache := laravel.new_redis_cache('127.0.0.1', 6379)
cache.connect() or { panic(err) }
store := laravel.new_redis_fuse_store(&cache)
app.bind[laravel.Fuse](laravel.new_fuse(cfg, store) or { panic(err) })

// or, for one host sharing a filesystem:
file_store := laravel.new_file_fuse_store(laravel.new_file_cache('storage/fuse'))
```

## Protecting a job

Register the job with `FuseMiddleware`:

```v ignore
mut mw := []laravel.JobMiddleware{}
mw << laravel.FuseMiddleware{ service: 'stripe', release: 20 }
reg.register_with_middleware('charge', charge_handler, mw)
```

While the circuit is closed the job runs and its outcome is recorded. While
open, the job is released with the configured delay and its attempts are not
counted. While half-open, only the probe admitted by the recovery strategy runs.

A handler can also release itself:

```v ignore
fn charge_handler(payload string, mut app laravel.Application) ! {
    return laravel.release_job(15)
}
```

## Direct use

```v ignore
f := app.make[laravel.Fuse]()
breaker := f.breaker('stripe')

if breaker.is_open() or { false } {
    // fallback
} else {
    result := call_stripe() or {
        breaker.record_failure(err) or {}
        return err
    }
    breaker.record_success() or {}
}
```

`stats()` returns the state, window counts, failure rate, threshold, timeout
and (while not closed) the probe candidate. `reset()`, `force_open()` and
`force_close()` control the circuit by hand.

## Commands

```sh
v run . fuse:status             # every service
v run . fuse:status stripe      # one service
v run . fuse:status --json      # machine-readable
v run . fuse:reset stripe
v run . fuse:open stripe
v run . fuse:close stripe
```

## Status page

Enable it (`FUSE_STATUS_PAGE_ENABLED=true` or `cfg.status_page.enabled`) and
register the routes in `bootstrap.boot()`:

```v ignore
laravel.register_fuse_status_routes(mut app, mut r)
```

`/fuse` serves a live dashboard and `/fuse/data` its JSON. Only the local
environment may open it unless `status_page.allow_remote` is set. The page
keeps the last 20 state transitions per service for 24 hours.

To protect it with your own auth in production, set `allow_remote` and pass
middleware names:

```v ignore
laravel.register_fuse_status_routes_with(mut app, mut r, ['auth']) // registers on the router
```

## Events

```v ignore
evts.listen[laravel.CircuitBreakerOpened](on_circuit_opened)
evts.listen[laravel.CircuitBreakerHalfOpen](on_circuit_half_open)
evts.listen[laravel.CircuitBreakerClosed](on_circuit_closed)
```

`CircuitBreakerOpened` carries `service`, `failure_rate`, `attempts` and
`failures`.

## Notes

- 429, 401 and 403 responses carried by `fuse.HttpError` do not trip the
  circuit; they still count as attempts.
- The in-memory queue has no delay: a held job stays queued for the next
  `work()` call. Durable queues honor the release delay.
- Peak hours are inclusive and may cross midnight (`Hours{22, 6}`).
- A panicking job cannot be classified as a failure: V has no recover.
