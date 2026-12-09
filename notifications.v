module laravel

// DbNotification is one stored database-channel notification.
pub struct DbNotification {
pub:
	user string
	kind string
	data string
mut:
	read bool
}

// DatabaseChannel stores notifications in memory for the database channel.
//
// SINGLE-PROCESS SCOPE: items vanish on restart and are invisible to other
// processes. Production deployments must persist to a database table;
// this type keeps the fan-out contract (`send/for_user/unread_count/mark_read`)
// so a persistent backend can replace it without changing callers.
pub struct DatabaseChannel {
mut:
	items []DbNotification
}

// new_database_channel creates an empty channel.
pub fn new_database_channel() DatabaseChannel {
	return DatabaseChannel{}
}

// send stores a notification.
pub fn (mut c DatabaseChannel) send(user string, kind string, data string) {
	c.items << DbNotification{user, kind, data, false}
}

// for_user returns every notification for user.
pub fn (c DatabaseChannel) for_user(user string) []DbNotification {
	mut out := []DbNotification{}
	for n in c.items {
		if n.user == user {
			out << n
		}
	}
	return out
}

// unread_count counts unread notifications for user.
pub fn (c DatabaseChannel) unread_count(user string) int {
	mut n := 0
	for item in c.items {
		if item.user == user && !item.read {
			n++
		}
	}
	return n
}

// mark_read marks every notification for user as read.
pub fn (mut c DatabaseChannel) mark_read(user string) {
	for mut item in c.items {
		if item.user == user {
			item.read = true
		}
	}
}

// Notification is a multi-channel message: `via` selects `mail`,
// `database`, and/or `broadcast` (broadcast logs to the bus).
pub struct Notification {
pub mut:
	via      []string
	mail     Mailable
	db_kind  string
	db_data  string
	bus_name string
}

// new_notification creates a notification for the given channels.
pub fn new_notification(channels []string) Notification {
	return Notification{ via: channels.clone() }
}

// Notifier fans a notification out to the configured channels.
pub struct Notifier {
mut:
	mail MailerService
	db   &DatabaseChannel
	bus  &StringBus
}

// new_notifier wires mail, database, and bus channels.
pub fn new_notifier(mut mail MailerService, mut db DatabaseChannel, mut bus StringBus) Notifier {
	return Notifier{mail, db, bus}
}

// send delivers to each channel in `via`.
pub fn (mut n Notifier) send(mut app Application, user string, notif Notification) ! {
	for ch in notif.via {
		match ch {
			'mail' {
				mut m := notif.mail
				if m.to == '' {
					m.to = user
				}
				n.mail.send(m)!
			}
			'database' {
				n.db.send(user, notif.db_kind, notif.db_data)
			}
			'broadcast' {
				name := if notif.bus_name == '' { 'notification' } else { notif.bus_name }
				n.bus.dispatch(app, name, notif.db_data)
			}
			else {
				return error('notifications: unknown channel `${ch}`')
			}
		}
	}
}
