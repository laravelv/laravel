---
title: Development
description: Laravel V guide to Development.
---

# Packages & Modularity

Laravel V ships a lean framework core plus one repo per concern. Each
extracted package is versioned independently and imported under the
`laravelv.` prefix — one org, one import style.

## The packages

| Package | Import | Repo |
| ------- | ------ | ---- |
| validation | `import laravelv.validation` | [laravelv/validation](https://github.com/laravelv/validation) |
| cache | `import laravelv.cache` | [laravelv/cache](https://github.com/laravelv/cache) |
| session | `import laravelv.session` | [laravelv/session](https://github.com/laravelv/session) |
| filesystem | `import laravelv.filesystem` | [laravelv/filesystem](https://github.com/laravelv/filesystem) |
| mail | `import laravelv.mail` | [laravelv/mail](https://github.com/laravelv/mail) |
| broadcasting | `import laravelv.broadcasting` | [laravelv/broadcasting](https://github.com/laravelv/broadcasting) |
| workflows | `import laravelv.workflows` | [laravelv/workflows](https://github.com/laravelv/workflows) |

Install a package next to your project and import it by its full path —
the qualifier stays the leaf name:

```sh
mkdir -p .vmodules/laravelv
git clone https://github.com/laravelv/cache .vmodules/laravelv/cache
git -C .vmodules/laravelv/cache checkout v0.6.0
```

```v
import laravelv.cache

mut c := cache.new_cache()
c.put('k', 'v', 60)
```

## Decision: split once, split cleanly

Early on the split was deliberately deferred: atomic refactors beat
cross-repo churn (~3k LOC framework), one CI pipeline guarded every module,
and modules compiled together with no version-skew. The packages are tagged
in lockstep with the framework (`v0.6.0` now) and moved out with their API
unchanged — only the import path gained the `laravelv.` prefix.

The framework still bundles in-tree implementations of the same concerns,
so the skeleton works with zero extra installs (`import laravelv.laravel` only).
Reach for a standalone `laravelv.*` repo when you want one concern without
the framework, or need to pin it independently.

## Module Manifests

`laravel.module_manifests()` lists every optional module:

```v
for m in laravel.module_manifests() {
    println('${m.name} ${m.version} — ${m.description}')
}
// orm, auth, queue, events, validation, cache, console,
// testing, mail, filesystem, notifications, scheduler, inertia
```

## Extension Points

| Concern | Hook |
| ------- | ---- |
| Services | `app.bind[T]()` in providers; read via `ctx.orm()/cache()/...` in handlers, `app.make[T]()` only in composition roots/tests |
| Lifecycle | `ServiceProvider.register / boot` |
| HTTP | `Router`, `MiddlewareFn`, `HandlerFn`, route cache `save/load/rehydrate` |
| CLI | `Console.register(cmd)` with `ConsoleCommand` interface |
| Events | `Events` (typed) + `StringBus` (named, wildcard, queue bridge) + `EventSubscriber` |
| Validation | `Validator` built-ins + `RuleRegistry` custom rules |
| Config | `Config` store with `save_cache / load_cache` |

Opt in per app by binding only what you need:

```v
pub fn (p AppServiceProvider) register(mut app laravel.Application) {
    app.bind[laravel.Config](laravel.new_config())
    app.bind[laravel.Cache](laravel.new_cache())
    app.bind[laravel.RuleRegistry](laravel.new_rule_registry())
    app.bind[laravel.StringBus](laravel.new_string_bus())
    app.bind[laravel.Scheduler](laravel.new_scheduler())
}
```

Next: [Architecture](../packages/container.md) · [Roadmap](https://github.com/laravelv/skeleton/blob/main/docs/roadmap.md)

