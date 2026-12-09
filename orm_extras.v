module laravel

// SchemaField describes one column for the schema builder.
pub struct SchemaField {
pub:
	name          string
	sql_type      string
	primary       bool
	autoinc       bool
	nullable      bool
	default_value string
}

// Schema builds CREATE TABLE statements without hand-written SQL.
// It complements `orm.create_table[T]()` for dynamic or generated tables.
pub struct Schema {
pub:
	table string
pub mut:
	fields []SchemaField
}

// new_schema starts a table definition.
pub fn new_schema(table string) Schema {
	return Schema{ table: table }
}

// increments adds an INTEGER PRIMARY KEY AUTOINCREMENT `id` column.
pub fn (mut s Schema) increments(name string) {
	s.fields << SchemaField{name, 'INTEGER', true, true, false, ''}
}

// string adds a TEXT column.
pub fn (mut s Schema) string(name string) {
	s.fields << SchemaField{name, 'TEXT', false, false, true, ''}
}

// boolean adds an INTEGER column used as a flag.
pub fn (mut s Schema) boolean(name string) {
	s.fields << SchemaField{name, 'INTEGER', false, false, true, '0'}
}

// timestamps adds nullable `created_at` / `updated_at` TEXT columns.
pub fn (mut s Schema) timestamps() {
	s.fields << SchemaField{'created_at', 'TEXT', false, false, true, ''}
	s.fields << SchemaField{'updated_at', 'TEXT', false, false, true, ''}
}

// soft_deletes adds a nullable `deleted_at` TEXT column.
pub fn (mut s Schema) soft_deletes() {
	s.fields << SchemaField{'deleted_at', 'TEXT', false, false, true, ''}
}

// to_sql renders the CREATE TABLE statement.
pub fn (s Schema) to_sql() string {
	mut cols := []string{}
	for f in s.fields {
		mut col := '${f.name} ${f.sql_type}'
		if f.primary && f.autoinc {
			col += ' PRIMARY KEY AUTOINCREMENT'
		} else if f.primary {
			col += ' PRIMARY KEY'
		}
		if !f.nullable {
			col += ' NOT NULL'
		}
		if f.default_value != '' {
			col += " DEFAULT '${f.default_value}'"
		}
		cols << col
	}
	return 'CREATE TABLE IF NOT EXISTS ${s.table} (${cols.join(', ')})'
}

// create executes the statement against orm.
pub fn (s Schema) create(mut orm ORM) ! {
	orm.exec_raw(s.to_sql())!
}

// Paginator slices an in-memory result set into pages.
pub struct Paginator[T] {
pub:
	items    []T
	total    int
	page     int
	per_page int
}

// paginate returns page (1-based) of items with per_page entries.
pub fn paginate[T](items []T, page int, per_page int) Paginator[T] {
	mut p := if page < 1 { 1 } else { page }
	mut pp := if per_page < 1 { 15 } else { per_page }
	start := (p - 1) * pp
	if start >= items.len {
		return Paginator[T]{[]T{}, items.len, p, pp}
	}
	mut end := start + pp
	if end > items.len {
		end = items.len
	}
	return Paginator[T]{items[start..end], items.len, p, pp}
}

// total_pages returns the number of pages.
pub fn (p Paginator[T]) total_pages() int {
	if p.per_page <= 0 {
		return 0
	}
	return (p.total + p.per_page - 1) / p.per_page
}

// filter_items returns items matching pred. This is the idiomatic
// relationship helper: fetch with `orm.all[T]()` then filter in memory,
// or push the predicate into raw SQL for large tables.
pub fn filter_items[T](items []T, pred fn (T) bool) []T {
	mut out := []T{}
	for item in items {
		if pred(item) {
			out << item
		}
	}
	return out
}

// ModelEvent names lifecycle hooks.
pub enum ModelEvent {
	creating
	created
	updating
	updated
	deleting
	deleted
}

// ModelHooks stores per-table lifecycle callbacks.
pub struct ModelHooks {
mut:
	handlers map[string][]fn (&Application, string)
}

// new_model_hooks creates an empty hook registry.
pub fn new_model_hooks() ModelHooks {
	return ModelHooks{
		handlers: map[string][]fn (&Application, string){}
	}
}

// on registers a handler for table + event.
pub fn (mut h ModelHooks) on(table string, event ModelEvent, handler fn (&Application, string)) {
	key := '${table}.${event}'
	if key in h.handlers {
		h.handlers[key] << handler
	} else {
		h.handlers[key] = [handler]
	}
}

// fire runs every handler for table + event.
pub fn (h ModelHooks) fire(app &Application, table string, event ModelEvent, id string) {
	key := '${table}.${event}'
	if handlers := h.handlers[key] {
		for handler in handlers {
			handler(app, id)
		}
	}
}

// Factory builds attribute maps for seeders and tests.
pub struct Factory {
pub mut:
	table      string
	sequence   int
	attributes map[string]string
}

// new_factory starts a factory for table.
pub fn new_factory(table string) Factory {
	return Factory{
		table:      table
		attributes: map[string]string{}
	}
}

// set pins an attribute.
pub fn (mut f Factory) set(key string, value string) {
	f.attributes[key] = value
}

// make returns the next attribute map with an incrementing sequence.
pub fn (mut f Factory) make() map[string]string {
	f.sequence++
	mut out := f.attributes.clone()
	out['sequence'] = '${f.sequence}'
	return out
}

// with_state returns the next attribute map with overrides applied
// (factory states: `admin`, `unverified`, ...). Base attributes stay pinned.
pub fn (mut f Factory) with_state(overrides map[string]string) map[string]string {
	mut out := f.make()
	for k, val in overrides {
		out[k] = val
	}
	return out
}

// times builds `n` sequential attribute maps (deterministic seed data).
pub fn (mut f Factory) times(n int) []map[string]string {
	mut out := []map[string]string{}
	for _ in 0 .. n {
		out << f.make()
	}
	return out
}
