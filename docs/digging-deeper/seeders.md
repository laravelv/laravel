---
title: Seeders
description: Starter data for Laravel V via compiled-in seeder functions.
---

# Seeders

Seeders insert starter and demo data. Like migrations, they are plain
functions compiled into the binary — no external runner, no SQL files to
lose.

## Writing Seeders

One file per table in `database/seeders/`, one `seed_*` function each,
executed in order by `run_all()`:

```v
// database/seeders/task_seeder.v
module seeders

import laravelv.laravel
import models

pub fn seed_tasks(mut orm laravel.ORM) ! {
    orm.save[models.Task](models.Task{ title: 'Sample task' })!
}

pub fn run_all(mut orm laravel.ORM) ! {
    seed_tasks(mut orm)!
    seed_posts(mut orm)!
}
```

Statements are plain ORM calls, so seeders automatically follow the
stock-0.5.2 rules (one generic `save[T]` type per binary — extra models go
through `exec_raw`). See [Models](orm.md).

## Running Seeders

```sh
v run . seed   # seeded
```

Seeders also run inside feature tests via `seeders.run_all(mut orm)` —
see [Testing](testing.md).

## Factories

For per-test objects without database round-trips, use
[Factories](factories.md): `factories.new_task('Write docs')`.

Next: [Migrations](migrations.md) · [Factories](factories.md) · [Testing](testing.md)
