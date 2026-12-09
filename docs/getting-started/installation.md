---
title: Installation
description: Laravel V guide to Installation.
---

# Installation

Create, configure, and run a Laravel V application in minutes.

## Requirements

- V 0.5.2 or newer (`v version`)
- A C compiler supported by V (`tcc`, `gcc`, or MSVC)
- SQLite amalgamation available to your V toolchain

Check your setup:

```sh
v version
v -check main.v
```

## Creating a Project

**From the installer (recommended, requires V — https://vlang.io):**

```sh
curl -fsSL https://raw.githubusercontent.com/laravelv/skeleton/main/installer.vsh -o installer.vsh
v run installer.vsh my-app
cd my-app
```

**From a source checkout:**

```sh
git clone https://github.com/laravelv/skeleton.git
cd laravel
v run . new my-app
cd my-app
```

The scaffold is a copy of the framework tree with `v.mod` renamed to your project name.

> [!TIP]
> Project names must be simple directory names. `..`, `/`, and `\` are rejected.

## Framework Module

Apps import the framework as `import laravelv.laravel`, so the module must live
at `~/.vmodules/laravelv/laravel`. The installer clones it there on first use.
You can also install it yourself:

```sh
v install laravelv.laravel          # from VPM, once published
# or pin a version:
v install laravelv.laravel@0.6.0
```

The app's `v.mod` lists it as a dependency, so `v install` inside the project
installs the framework too. Without it, `import laravelv.laravel` fails to
resolve.

## Running the Application

```sh
v run .
```

Open `http://localhost:8080`. The example app serves `Home` at `/` and a JSON task API at `/tasks`.

Build an optimized binary:

```sh
v -prod .
./my-app
```

## Configuration

Laravel V has no `.env` loader. Configuration is code:

| Concern | Location |
| ------- | -------- |
| Services and bindings | `providers/app_service_provider.v` |
| Bootstrapping | `bootstrap/app.v` (`boot()`, `migrate()`, `seed()`) |
| Routes | `routes/web.v` |
| Models | `models/` |
| Controllers | `handlers/task/` |

The default provider binds everything the example needs:

```v
pub fn (p AppServiceProvider) register(mut app laravel.Application) {
    mut orm := laravel.new_orm(':memory:') or { panic(err) }
    orm.create_table[models.Task]() or { panic(err) }
    app.bind[laravel.ORM](orm)
    app.bind[laravel.Cache](laravel.new_cache())
    app.bind[laravel.Validator](laravel.new_validator())
    app.bind[laravel.Events](laravel.new_events())
    app.bind[laravel.Queue](laravel.new_queue())
    app.bind[laravel.Auth](laravel.new_auth())
}
```

Swap `':memory:'` for a file path (e.g. `storage/app.sqlite`) for persistence. See [Database](../digging-deeper/database.md).

## Verifying Your Install

```sh
v test tests/
v run . migrate
v run . seed
v run . queue:work
```

Next: [Directory Structure](directory-structure.md) · [Architecture](../packages/container.md)
