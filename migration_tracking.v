module laravel

import os
import time

// Tracked migrations: each applied file is recorded in `schema_migrations`
// (name + batch + timestamp), every file runs inside its own transaction,
// and only pending files run. `run_migrations` (untracked, legacy) is kept
// for single-shot setups; new code should use `run_migrations_tracked`
// plus `migration_status` / `migrate_rollback_batch` / `migrate_fresh`.
pub struct MigrationStatus {
pub:
	name    string
	applied bool
	batch   int
}

// ensure_migrations_table creates the bookkeeping table when missing.
pub fn ensure_migrations_table(mut orm ORM) ! {
	orm.exec_raw('CREATE TABLE IF NOT EXISTS schema_migrations (name TEXT PRIMARY KEY, batch INTEGER NOT NULL, applied_at INTEGER NOT NULL)')!
}

// applied_migrations returns recorded names in apply order.
pub fn applied_migrations(mut orm ORM) []string {
	rows := orm.db.exec('SELECT name FROM schema_migrations ORDER BY rowid') or {
		return []string{}
	}
	mut out := []string{}
	for r in rows {
		if r.vals.len > 0 {
			out << r.vals[0]
		}
	}
	return out
}

// applied_batches maps migration name to its batch number.
pub fn applied_batches(mut orm ORM) map[string]int {
	rows := orm.db.exec('SELECT name, batch FROM schema_migrations ORDER BY rowid') or {
		return map[string]int{}
	}
	mut out := map[string]int{}
	for r in rows {
		if r.vals.len > 1 {
			out[r.vals[0]] = r.vals[1].int()
		}
	}
	return out
}

// next_migration_batch returns one past the highest recorded batch.
pub fn next_migration_batch(mut orm ORM) int {
	rows := orm.db.exec('SELECT max(batch) FROM schema_migrations') or { return 1 }
	if rows.len == 0 || rows[0].vals.len == 0 || rows[0].vals[0] == '' {
		return 1
	}
	return rows[0].vals[0].int() + 1
}

fn migration_files(dir string, suffix string, exclude_suffix string) []string {
	files := os.ls(dir) or { return []string{} }
	mut out := []string{}
	for file in files {
		if !file.ends_with(suffix) {
			continue
		}
		if exclude_suffix != '' && file.ends_with(exclude_suffix) {
			continue
		}
		out << file
	}
	out.sort()
	return out
}

fn quote_ident(s string) string {
	return "'" + s.replace("'", "''") + "'"
}

// run_migrations_tracked applies every pending `.sql` file (excluding
// `.down.sql`) in order, each inside a transaction, recording name + batch.
// Already-applied files are skipped. Returns the newly applied names.
pub fn run_migrations_tracked(mut orm ORM, dir string) ![]string {
	ensure_migrations_table(mut orm)!
	done := applied_migrations(mut orm)
	batch := next_migration_batch(mut orm)
	mut applied := []string{}
	for file in migration_files(dir, '.sql', '.down.sql') {
		if file in done {
			continue
		}
		sql_text := os.read_file('${dir}/${file}')!
		now := time.now().unix()
		orm.begin()!
		orm.exec_raw(sql_text) or {
			orm.rollback() or {}
			return err
		}
		orm.exec_raw('INSERT INTO schema_migrations (name, batch, applied_at) VALUES (${quote_ident(file)}, ${batch}, ${now})') or {
			orm.rollback() or {}
			return err
		}
		orm.commit()!
		applied << file
	}
	return applied
}

// migration_status pairs every `.sql` file with its applied state.
pub fn migration_status(mut orm ORM, dir string) []MigrationStatus {
	ensure_migrations_table(mut orm) or { return []MigrationStatus{} }
	batches := applied_batches(mut orm)
	mut out := []MigrationStatus{}
	for file in migration_files(dir, '.sql', '.down.sql') {
		if b := batches[file] {
			out << MigrationStatus{file, true, b}
		} else {
			out << MigrationStatus{file, false, 0}
		}
	}
	return out
}

// migrate_rollback_batch reverses the latest batch: every `.down.sql` whose
// base name was applied in `batch` runs in reverse order inside one
// transaction, then the rows are deleted. Returns the rolled-back names.
pub fn migrate_rollback_batch(mut orm ORM, dir string, batch int) ![]string {
	ensure_migrations_table(mut orm)!
	batches := applied_batches(mut orm)
	mut names := []string{}
	for file in migration_files(dir, '.down.sql', '') {
		base := file.all_before('.down.sql') + '.sql'
		if b := batches[base] {
			if b == batch {
				names << file
			}
		}
	}
	names.sort()
	names.reverse()
	mut rolled := []string{}
	orm.begin()!
	for file in names {
		sql_text := os.read_file('${dir}/${file}') or {
			orm.rollback() or {}
			return err
		}
		orm.exec_raw(sql_text) or {
			orm.rollback() or {}
			return err
		}
		base := file.all_before('.down.sql') + '.sql'
		orm.exec_raw('DELETE FROM schema_migrations WHERE name = ${quote_ident(base)}') or {
			orm.rollback() or {}
			return err
		}
	}
	orm.commit()!
	for file in names {
		rolled << file.all_before('.down.sql') + '.sql'
	}
	return rolled
}

// latest_migration_batch returns the highest recorded batch (0 when none).
pub fn latest_migration_batch(mut orm ORM) int {
	batches := applied_batches(mut orm)
	mut max := 0
	for _, b in batches {
		if b > max {
			max = b
		}
	}
	return max
}
