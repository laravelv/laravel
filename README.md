# Laravel V — Framework Core

[![CI](https://github.com/laravelv/laravel/actions/workflows/ci.yml/badge.svg)](https://github.com/laravelv/laravel/actions/workflows/ci.yml) [![Version](https://img.shields.io/github/v/tag/laravelv/laravel)](https://github.com/laravelv/laravel/releases)

The reusable framework module behind Laravel V, analogous to
[`laravel/go-framework`](https://github.com/laravel/go) (`go.laravel.com`):
service container, service providers, facades, HTTP kernel, routing engine,
middleware pipeline, bootstrap options, configuration, views helpers, and
HTTP testing utilities. Application code lives in
[`laravelv/skeleton`](https://github.com/laravelv/skeleton); feature packages
(`orm`, `cache`, `validation`, ...) depend on this module.

## Install

V resolves this module from `.vmodules`. Pin a version next to your app:

```sh
mkdir -p .vmodules
git clone https://github.com/laravelv/laravel .vmodules/laravelv/laravel
git -C .vmodules/laravelv/laravel checkout v0.6.0
```

Then `import laravelv.laravel` in your code. No registry, no globals — the directory
name `laravel` is the module name (files declare `module laravel`).

Version-matched guides live in [`docs/`](docs/) (mirrored on the
[docs site](https://laravelv.github.io/docs)); agents should read them on
disk. See the skeleton's [framework guide](https://github.com/laravelv/skeleton/blob/main/docs/framework.md)
for pinning and versioning policy.

## Layout

The full reusable `laravel` module (application code lives in the
[`laravel`](https://github.com/laravelv/skeleton) skeleton):

- **Core**: `application.v` (container), `application_ext.v` (remember/forget),
  `contracts.v` (providers, console, manifests), `router.v`,
  `resource_routing.v` (resource sets, fallback), `router_cache.v`,
  `options.v` (`Options`/`base_app`/`register_core`/`run`), `config.v`, `events.v`,
  `events_bus.v`, `testing.v`, `http_assert.v`
- **Features**: `orm.v` + `orm_extras.v` + `database.v` + `migration.v` +
  `migration_tracking.v` + `transactions.v` + `database_config.v`,
  `validation.v` + `validation_custom.v`, `cache.v` + `cache_store.v` +
  `redis_store.v`, `session.v` + `session_codec.v`,
  `auth.v` + `auth_tokens.v` + `csrf.v` + `throttle.v`,
  `queue.v` + `queue_jobs.v` + `durable_queue.v` +
  `redis_queue.v` + `sqs_queue.v` (explicit unsupported) + `redis_jobqueue.v`,
  `workflows` in `workflow.v`,
  `mailer.v`, `notifications.v` + `db_notifications.v`, `filesystem.v` + `uploads.v`,
  `websocket.v` (transport) + `broadcasting.v` (channels/fan-out),
  `inertia.v`, `scheduler.v`, `logging.v`, `file_lock.v`,
  `session_store.v`
- **Frontend/API**: `view.v` + `templates.v`, `vite.v`, `assets.v`, `openapi.v`, `api.v`
- **Facades**: `facades.v` (`app_router`, `app_orm`, `app_cache`,
  `app_validator`, `app_events`, `app_queue`, `app_auth`)

## Rules

- This module imports nothing but the V standard library (`veb`, `os`, ...).
  It must never depend on a feature package — packages depend on it.
- `V 0.5.2` pinned (stock `7647ce1`): no map copies, `x.json2` with explicit
  options, no uppercase fn names, interface slices built with append.
- `v fmt -w` touched files before committing.

## Test

```sh
v vet . && v test .
```

## License

MIT — see [LICENSE](LICENSE).
