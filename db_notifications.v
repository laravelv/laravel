module laravel

import time

// StoredNotification is one persistent database-channel notification.
pub struct StoredNotification {
pub:
	id         i64
	user       string
	kind       string
	data       string
	read       bool
	created_at i64
}

// DbNotificationStore persists notifications in a `notifications` table:
// durable across restarts and visible to every process on the same
// database. Drop-in replacement for the in-memory `DatabaseChannel` with
// the same fan-out contract (`send/for_user/unread_count/mark_read`)
// plus history pagination and retention pruning.
pub struct DbNotificationStore {
mut:
	orm ORM
}

// new_db_notification_store creates the table when missing.
pub fn new_db_notification_store(mut orm ORM) !DbNotificationStore {
	orm.exec_raw('CREATE TABLE IF NOT EXISTS notifications (id INTEGER PRIMARY KEY AUTOINCREMENT, user TEXT NOT NULL, kind TEXT NOT NULL, data TEXT NOT NULL, read INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL)')!
	return DbNotificationStore{orm}
}

// send stores a notification and returns its id.
pub fn (mut s DbNotificationStore) send(user string, kind string, data string) !i64 {
	now := time.now().unix()
	s.orm.exec_raw('INSERT INTO notifications (user, kind, data, read, created_at) VALUES (${quote_ident(user)}, ${quote_ident(kind)}, ${quote_ident(data)}, 0, ${now})')!
	rows := s.orm.db.exec('SELECT last_insert_rowid()') or {
		return error('notifications: cannot read rowid')
	}
	if rows.len == 0 || rows[0].vals.len == 0 {
		return error('notifications: cannot read rowid')
	}
	return rows[0].vals[0].i64()
}

// for_user returns the newest `limit` notifications for user (0 = all).
pub fn (mut s DbNotificationStore) for_user(user string, limit int) []StoredNotification {
	lim := if limit > 0 { ' LIMIT ${limit}' } else { '' }
	rows := s.orm.db.exec('SELECT id, user, kind, data, read, created_at FROM notifications WHERE user = ${quote_ident(user)} ORDER BY id DESC${lim}') or {
		return []StoredNotification{}
	}
	mut out := []StoredNotification{}
	for r in rows {
		if r.vals.len < 6 {
			continue
		}
		out << StoredNotification{r.vals[0].i64(), r.vals[1], r.vals[2], r.vals[3], r.vals[4].int() == 1, r.vals[5].i64()}
	}
	return out
}

// unread_count counts unread notifications for user.
pub fn (mut s DbNotificationStore) unread_count(user string) int {
	rows := s.orm.db.exec('SELECT count(*) FROM notifications WHERE user = ${quote_ident(user)} AND read = 0') or {
		return 0
	}
	if rows.len == 0 || rows[0].vals.len == 0 {
		return 0
	}
	return rows[0].vals[0].int()
}

// mark_read marks every notification for user as read.
pub fn (mut s DbNotificationStore) mark_read(user string) ! {
	s.orm.exec_raw('UPDATE notifications SET read = 1 WHERE user = ${quote_ident(user)}')!
}

// mark_read_id marks one notification (scoped to its owner).
pub fn (mut s DbNotificationStore) mark_read_id(id i64, user string) ! {
	s.orm.exec_raw('UPDATE notifications SET read = 1 WHERE id = ${id} AND user = ${quote_ident(user)}')!
}

// prune deletes read notifications older than `days` and returns the count.
pub fn (mut s DbNotificationStore) prune(days int) int {
	cutoff := time.now().unix() - i64(days) * 86400
	s.orm.exec_raw('DELETE FROM notifications WHERE read = 1 AND created_at < ${cutoff}') or {
		return 0
	}
	rows := s.orm.db.exec('SELECT changes()') or { return 0 }
	if rows.len == 0 || rows[0].vals.len == 0 {
		return 0
	}
	return rows[0].vals[0].int()
}
