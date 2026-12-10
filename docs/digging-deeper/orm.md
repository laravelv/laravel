---
title: Models
description: Plain-struct Eloquent-style models with a fluent, type-checked query surface.
---

# Models

Models are plain V structs with table attributes — no base class, no
runtime magic. The ORM maps them to SQLite tables; queries are explicit
functions that receive the connection.

## Defining Models

```v
module models

@[table: 'tasks']
pub struct Task {
pub mut:
    id        int @[primary; sql: serial]
    title     string
    completed bool
    user_id   int
}

pub fn (t Task) is_pending() bool {
    return !t.completed
}
```

Conventions: `@[table: 'x']` names the table, `@[primary; sql: serial]`
marks the autoincrement key, `pub mut` fields map to columns.

## Querying

Pass the connection explicitly — models never reach into a container:

```v
tasks := ctx.orm().all[models.Task]()
task  := ctx.orm().find[models.Task](id) or { return ctx.not_found() }
```

| Call | Effect |
| ---- | ------ |
| `orm.all[T]()` | Every row as `[]T` |
| `orm.find[T](id)` | One row or `none` |
| `orm.save[T](item)` | `INSERT` (one model type per binary on stock 0.5.3 — see below) |
| `orm.count(table)` | `SELECT count(*)` as `int` |
| `orm.exec_raw(sql)` | Anything else (updates, deletes, joins) |

> **Stock 0.5.3 note:** each generic `sql` query instantiates once per
> model type per binary. The canonical model uses `save[T]`/`all[T]`/
> `find[T]`; extra models read and write through `exec_raw` and `count()`.
> Escape interpolated strings (`.replace("'", "''")`) and `.int()` ids.

## Hooks and Factories

- `ModelHooks` observe table events (`on(table, event, handler)`).
- `paginate(items, page, per_page)` and `filter_items(items, pred)` shape
  in-memory results.
- Factories are pure constructors (`factories.new_task(title)`) for tests
  and seeders — no database access. See [Factories](factories.md).

## Validation on Models

Implement `Validatable` for domain invariants the compiler checks:

```v
pub fn (t Task) validate() ! {
    if t.title == '' {
        return error('validation: title is required')
    }
}
```

Next: [Database](database.md) · [Migrations](migrations.md) · [Validation](../the-basics/validation.md)
