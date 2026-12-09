---
layout: home

hero:
  name: Laravel V
  text: A full-stack web framework for ambitious V applications.
  tagline: Routing, validation, ORM, queues, auth, Inertia, and testing — batteries included, statically typed, no globals.
  actions:
    - theme: brand
      text: Get Started
      link: /getting-started/installation
    - theme: alt
      text: View on GitHub
      link: https://github.com/laravelv/skeleton

features:
  - title: Explicit by design
    details: Routes, middleware, and services are wired as plain values in bootstrap.options(). No container magic, no globals — every dependency is visible.
  - title: Batteries included
    details: Router, SQLite ORM, migrations, validation, cache, events, queues, auth, mail, notifications, sessions, Inertia, and testing out of the box.
  - title: Statically typed
    details: Handler signatures, service accessors, and Validatable models are checked at compile time. V catches what other frameworks leave for production.
  - title: Fast by construction
    details: veb-powered HTTP, in-process dispatch for tests, and a stock V 0.5.2 CI loop that keeps every commit green.
---

## New here?

Start with [Installation](/getting-started/installation), then read
[Request Lifecycle](/getting-started/lifecycle) to see how an application
fits together. Coming from PHP or Go? The
[Tutorials](/tutorials/blog) walk you through a blog, an authenticated API,
queues, and testing.

## At a glance

```v
// routes/web.v
import handlers.task
import handlers.welcome

pub fn web(mut r &laravel.Router, cfg &laravel.Config) {
    r.get('/', welcome.show)
    r.get_named('/tasks', task.index, 'tasks.index')
    r.post('/tasks', task.store)
    r.fallback(laravel.not_found_handler)
}
```

```v
// handlers/task/task.v
module task

pub fn index(mut ctx laravel.Context) veb.Result {
    tasks := ctx.orm().all[models.Task]()
    return ctx.json(tasks)
}
```

## Ecosystem

Laravel V is a [GitHub organization](https://github.com/laravelv) of small,
focused repositories — one framework, one app skeleton, one package per
concern:

| Repo | Import | What it is |
| ---- | ------ | ---------- |
| [laravelv/skeleton](https://github.com/laravelv/skeleton) | — (app skeleton) | `bootstrap/`, `routes/`, `handlers/`, `models/`, `providers/`, `commands/`, tests |
| [laravelv/laravel](https://github.com/laravelv/laravel) | `import laravelv.laravel` | Reusable `laravel` module — container, router, ORM, validation, cache, auth, queues, and more (consumed via `.vmodules/laravelv/laravel`) |
| [laravelv/validation](https://github.com/laravelv/validation) | `import laravelv.validation` | Pipe-rule validation engine + custom-rule registry |
| [laravelv/cache](https://github.com/laravelv/cache) | `import laravelv.cache` | Memory, file, and tagged cache stores |
| [laravelv/session](https://github.com/laravelv/session) | `import laravelv.session` | Session store |
| [laravelv/filesystem](https://github.com/laravelv/filesystem) | `import laravelv.filesystem` | Local-disk filesystem abstraction |
| [laravelv/mail](https://github.com/laravelv/mail) | `import laravelv.mail` | Mailables with log and SMTP drivers |
| [laravelv/broadcasting](https://github.com/laravelv/broadcasting) | `import laravelv.broadcasting` | WebSocket broadcasting with channel authorization |
| [laravelv/workflows](https://github.com/laravelv/workflows) | `import laravelv.workflows` | Durable, checkpointed multi-step workflows |
| [laravelv/benchmark](https://github.com/laravelv/benchmark) | — (CI scripts) | Continuous Laravel V vs Laravel Go load benchmarks |
| [laravelv/docs](https://github.com/laravelv/docs) | — (this site) | Version-matched guides (also bundled in `framework/docs` and the skeleton `docs/`) |

New apps start from the skeleton:

```sh
curl -fsSL https://raw.githubusercontent.com/laravelv/skeleton/main/installer.vsh -o installer.vsh
v run installer.vsh my-app
cd my-app && v run .
```

<PageFeedback />
