---
title: Testing
description: Laravel V guide to Testing.
---

# Testing

Run the suite with V's built-in tester. HTTP tests dispatch through the router — no network listener, no flakiness.

## Running Tests

```sh
v test tests/            # full suite
v test tests/http_test.v # one file
```

## HTTP Tests

`test_request(app, method, url, data)` builds a `veb` request and renders it through `App`:

```v
import laravelv.laravel
import bootstrap

fn test_tasks_index() {
    app := bootstrap.boot()
    ctx := laravel.test_request(app, 'GET', '/tasks', '') or {
        assert false, err.msg()
        return
    }
    assert ctx.res.body == '[]'
}
```

Seed state first via the container:

```v
fn test_create_task() {
    app := bootstrap.boot()
    mut orm := app.make[laravel.ORM]()
    orm.save[models.Task](models.Task{ title: 'Test' }) or { panic(err) }
    assert orm.all[models.Task]().len == 1
}
```

## Assertions

```v
laravel.assert_status(ctx, 200)
laravel.assert_see(ctx, '[]')
laravel.assert_json_field(body, 'title', 'Ship it')
```

## Mocking & Snapshots

```v
laravel.mock_service[laravel.Cache](mut app, laravel.new_cache())

snap := laravel.new_snapshot('tests/snapshots')
snap.assert_match('tasks-index', ctx.res.body)!
```

## What's Covered

| File | Covers |
| ---- | ------ |
| `core_test.v` | Container, router, ORM |
| `http_test.v` | Route dispatch via `test_request` |
| `features_test.v` | Cache, validation, events, queues, auth, sessions |
| `orm_test.v` | Models, migrations, multi-connection manager |
| `mcp_test.v` | Artisan / MCP surface |
| `comprehensive_test.v` | Every public service end-to-end |
| `new_modules_test.v` | Config, rules, stores, bus, jobs, tokens, ORM extras, mail, FS, notifications, scheduler, route cache |
| `router_fuzz_test.v` | 50-route matrix, params, wildcards, method isolation |
| `validation_fuzz_test.v` | Rule corpus with field-specific failures |

> [!TIP]
> Bind `':memory:'` SQLite in tests for isolation. Each `bootstrap.boot()` creates a fresh ORM, so tests never leak rows.

Next: [Database](database.md) · [Artisan CLI](console.md)
