module laravel

import db.sqlite

// ORM wraps a SQLite connection.
@[heap]
pub struct ORM {
mut:
	db sqlite.DB
pub mut:
	tx_depth int
}

pub fn new_orm(path string) !ORM {
	mut db := sqlite.connect(path) or { return err }
	return ORM{
		db: db
	}
}

pub fn (o ORM) exec_raw(sql_stmt string) ! {
	o.db.exec(sql_stmt) or { return err }
}

// query_raw runs a statement and returns its rows, for callers outside this
// module that need to read a result set without touching the private db field.
pub fn (o ORM) query_raw(sql_stmt string) ![]sqlite.Row {
	return o.db.exec(sql_stmt)!
}

pub fn (o ORM) create_table[T]() ! {
	sql o.db {
		create table T
	} or { return err }
}

pub fn (o ORM) save[T](item T) ! {
	sql o.db {
		insert item into T
	} or { return err }
}

pub fn (o ORM) all[T]() []T {
	res := sql o.db {
		select from T
	} or { return []T{} }
	return res
}

pub fn (o ORM) find[T](id int) !T {
	res := sql o.db {
		select from T where id == id
	} or { return err }
	if res.len == 0 {
		return error('orm: record not found')
	}
	return res[0]
}

// count returns the row count for a table. It exists because stock V 0.5.2
// instantiates each generic `sql` query once per model type per binary: the
// canonical model (Task) uses `all[T]`/`find[T]`/`save[T]` while every extra
// model reads and writes through plain SQL here.
pub fn (o ORM) count(table string) int {
	rows := o.db.exec('select count(*) from ${table}') or { return 0 }
	if rows.len == 0 || rows[0].vals.len == 0 {
		return 0
	}
	return rows[0].vals[0].int()
}
