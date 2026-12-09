# Agent Guide — laravelv/laravel

Framework (full `laravel` module). Rules from the skeleton AGENTS.md apply.

## What belongs here

Everything reusable: container, router, HTTP kernel, `Options`/`run`,
config, events, testing utilities, views, PLUS all feature modules (ORM,
validation, cache, session, auth, queue, workflows, mail, notifications,
filesystem, broadcasting, inertia, scheduler). Application code
(`main.v`, `bootstrap/`, `routes/`, `models/`, `providers/`, `commands/`, ...)
lives in `laravelv/skeleton` and nowhere else.

## Constraints

- The skeleton consumes this repo as `.vmodules/laravelv/laravel` — keep `module
  laravel` on every file and never rename the module.
- Root `_test.v` files use `module laravel` (they compile with the package
  under `v test .`).
- Stock V 0.5.2 pinned: no map copies, `x.json2` with explicit options, no
  uppercase fn names, generic `sql` instantiated once per model type,
  **no cross-module fn values in struct fields or fn arguments** (runtime
  crash) — route files use direct calls; see `options.v` note.
- Verify with `v vet .` and `v test .` locally plus the stock loop before push.

## Architecture decision (2026-12): module path and package ownership

- Apps import the framework as `import laravelv.laravel`; it installs at
  `~/.vmodules/laravelv/laravel`. The V module is still named `laravel`, so
  code keeps `laravel.Router` and only the import line changes. `v.mod`
  dependencies are import paths; V has no alias syntax for them.
- Org layout: the framework repo is `laravelv/laravel` and the skeleton is
  `laravelv/skeleton` (renamed from `laravelv/framework` and `laravelv/laravel`).
- Feature packages are canonical: `session`, `cache`, `mail`, `validation`,
  `workflows`, `filesystem`, `broadcasting`, `fuse`. The framework imports
  them instead of keeping mirrored copies.
- Dependency direction after the split: app → framework → packages. Packages
  never import the framework; package facades that need the container move to
  the app or the framework.
- `v install` resolves a module's v.mod dependencies recursively, so an app
  only lists `laravelv.laravel` and receives the package graph transitively.
- Migration order: path/import change first, then one feature at a time
  (session first), keeping the whole suite green between steps.
- Split status (2026-12): canonical in packages: `session` (value + codec),
  `workflows`, `mail`, `filesystem`, `broadcasting` (WebSocket server),
  `validation`, `fuse` core. The framework keeps integration adapters:
  session stores and flash/form helpers, Fuse queue middleware/commands/status
  page.
- `cache` is still mirrored: stock V cannot resolve generic methods
  (`Cache.get[T]`) through a cross-module type alias, so the split needs
  explicit `cache.Cache` references everywhere or a delegating wrapper type.

## Bundled Docs

`docs/` carries the version-matched Markdown guides (same source as the
[docs site](https://laravelv.github.io/docs)). Agents: read these files on
disk instead of guessing APIs — they describe exactly this tag's behavior
(see `docs/getting-started/lifecycle.md` for the request path).
Keep the bundle byte-identical to `laravelv/docs/docs/` (names and content);
refresh it from the site before tagging a release, and never edit the two
copies independently.
