module laravel

import os

// PostgresConfig and MysqlConfig: connection descriptors for backends
// beyond SQLite.
//
// STATUS: API only. The V ORM (`sql ...`) supports `db.pg`/`db.mysql`
// natively, but this repo pins builds that must compile without client
// libraries, and no PG/MySQL server is asserted in CI — so there is no
// `new_orm_pg` here yet. These types already do the portable work (DSN
// building, validation, env loading) and are unit-tested; the driver
// constructors land with the client-library-gated build (tracked in
// WORKSPACE_PROGRESS.md). Do NOT treat SQLite semantics (last_insert_rowid,
// `?`-free literals) as portable — see `quote_ident` discipline.
pub struct PostgresConfig {
pub:
	host     string = '127.0.0.1'
	port     int    = 5432
	user     string
	password string
	dbname   string
	sslmode  string = 'prefer'
}

// postgres_from_env loads `PGHOST/PGPORT/PGUSER/PGPASSWORD/PGDATABASE/PGSSLMODE`.
pub fn postgres_from_env() PostgresConfig {
	return PostgresConfig{
		host:     env_or('PGHOST', '127.0.0.1')
		port:     env_or('PGPORT', '5432').int()
		user:     env_or('PGUSER', '')
		password: env_or('PGPASSWORD', '')
		dbname:   env_or('PGDATABASE', '')
		sslmode:  env_or('PGSSLMODE', 'prefer')
	}
}

// dsn renders a libpq connection string. Empty user/dbname are omitted;
// the password is included verbatim (pass it via env, never logs).
pub fn (c PostgresConfig) dsn() string {
	mut parts := ['host=${c.host}', 'port=${c.port}', 'sslmode=${c.sslmode}']
	if c.user != '' {
		parts << 'user=${c.user}'
	}
	if c.password != '' {
		parts << "password='${c.password}'"
	}
	if c.dbname != '' {
		parts << 'dbname=${c.dbname}'
	}
	return parts.join(' ')
}

// validate rejects empty hosts/ports and unknown sslmodes.
pub fn (c PostgresConfig) validate() ! {
	if c.host == '' {
		return error('postgres: host is required')
	}
	if c.port <= 0 || c.port > 65535 {
		return error('postgres: invalid port')
	}
	if c.sslmode !in ['disable', 'allow', 'prefer', 'require', 'verify-ca', 'verify-full'] {
		return error('postgres: invalid sslmode')
	}
}

// MysqlConfig mirrors PostgresConfig for MySQL/MariaDB.
pub struct MysqlConfig {
pub:
	host     string = '127.0.0.1'
	port     int    = 3306
	user     string
	password string
	dbname   string
	tls      string = 'preferred'
}

// mysql_from_env loads `MYSQL_HOST/PORT/USER/PASSWORD/DATABASE/TLS`.
pub fn mysql_from_env() MysqlConfig {
	return MysqlConfig{
		host:     env_or('MYSQL_HOST', '127.0.0.1')
		port:     env_or('MYSQL_PORT', '3306').int()
		user:     env_or('MYSQL_USER', '')
		password: env_or('MYSQL_PASSWORD', '')
		dbname:   env_or('MYSQL_DATABASE', '')
		tls:      env_or('MYSQL_TLS', 'preferred')
	}
}

// dsn renders a Go-style `user:pass@tcp(host:port)/dbname` DSN.
pub fn (c MysqlConfig) dsn() string {
	mut auth := c.user
	if c.password != '' {
		auth += ':${c.password}'
	}
	if auth != '' {
		auth += '@'
	}
	return '${auth}tcp(${c.host}:${c.port})/${c.dbname}'
}

// validate rejects empty hosts/ports.
pub fn (c MysqlConfig) validate() ! {
	if c.host == '' {
		return error('mysql: host is required')
	}
	if c.port <= 0 || c.port > 65535 {
		return error('mysql: invalid port')
	}
}

fn env_or(key string, fallback string) string {
	val := os.getenv(key)
	if val == '' {
		return fallback
	}
	return val
}
