---
title: Starter Kits
description: Scaffold a new Laravel V application from the skeleton or a blank module.
---

# Starter Kits

The fastest way to start is the application skeleton — the same layout
every guide assumes:

```text
my-app/
  main.v                  # thin entry: laravel.run(...)
  bootstrap/app.v         # options() + boot() + migrate() + seed()
  routes/web.v api.v channels.v
  handlers/ app/ jobs/ events/ listeners/ commands/ services/
  database/migrations|seeders|factories/
  resources/js/pages/     # Inertia pages
  tests/feature/          # full-stack tests
```

## From the Skeleton

```sh
git clone https://github.com/laravelv/skeleton my-app
cd my-app
mkdir -p ~/.vmodules
git clone https://github.com/laravelv/laravel ~/.vmodules/laravelv/laravel
git -C ~/.vmodules/laravelv/laravel checkout v0.6.0
v test tests/   # 11 files, all green
v run .         # serve on :8080
```

Pin the framework version from the [framework guide](https://github.com/laravelv/skeleton/blob/main/docs/framework.md) —
the skeleton CI pins the same tag.

## From Scratch with `v new`

Inside a skeleton checkout, scaffold a blank project that inherits the
layout:

```sh
v run . new my-app
cd my-app && v test tests/ && v run .
```

`new` copies the project tree (minus `.git`, caches, and generated
output) and renames the module, so generators (`make:handler`,
`make:model`, `make:seeder`) keep working.

## What You Get

- Web, API, and channel routes with a `/up` health check.
- SQLite ORM with compiled-in migrations, seeders, and factories.
- Auth tokens, gates, validation, cache, events, queues, workflows.
- Feature-test harness (`test_request`, no network listener).
- Artisan-style CLI plus an MCP server for AI agents (`v run . mcp`).

Next: [Installation](installation.md) · [Directory Structure](directory-structure.md) · [Tutorial: Blog](/tutorials/blog)
