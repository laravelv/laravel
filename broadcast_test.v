module laravel

fn test_channel_auth() {
	cfg := BroadcastConfig{
		app_key:    'key123'
		app_secret: 'secret-0123456789abcdef'
	}
	assert channel_kind_of('news') == .public
	assert channel_kind_of('private-chat') == .private
	assert channel_kind_of('presence-room') == .presence
	sig := cfg.sign('1.1', 'private-chat')
	assert sig.starts_with('key123:')
	assert cfg.verify('1.1', 'private-chat', sig)
	assert !cfg.verify('1.1', 'private-chat', sig + 'x')
	assert !cfg.verify('2.2', 'private-chat', sig)
	empty := BroadcastConfig{}
	assert empty.sign('1.1', 'c') == ''
	assert !empty.verify('1.1', 'c', 'x')
	// Public channels need no token and yield no reply.
	mut auth := new_auth_with_secret('s', '', '', 3600)
	assert authorize_channel(cfg, ChannelAuthRequest{'1.1', 'news'}) == none
	// Private without secret fails closed.
	priv := authorize_channel(empty, ChannelAuthRequest{'1.1', 'private-x'})
	assert priv == none
	ok := authorize_channel(cfg, ChannelAuthRequest{'1.1', 'private-x'}) or {
		panic('must authorize')
	}
	assert cfg.verify('1.1', 'private-x', ok)
}

fn test_private_ownership() {
	cfg := BroadcastConfig{
		app_key:    'k'
		app_secret: 'secret-0123456789abcdef'
	}
	mut auth := new_auth_with_secret('s', '', '', 3600)
	mine := auth.issue_token('amina')
	other := auth.issue_token('bilal')
	mut req := ChannelAuthRequest{'9.9', 'private-user.amina'}
	assert authorize_private_token(cfg, req, mine, &auth) != none
	assert authorize_private_token(cfg, req, other, &auth) == none
	assert authorize_private_token(cfg, req, 'forged', &auth) == none
	req = ChannelAuthRequest{'', 'private-user.amina'}
	assert authorize_private_token(cfg, req, mine, &auth) == none
}

fn test_broadcast_envelope() {
	ev := BroadcastEvent{'orders', 'shipped', 'id:42'}
	raw := ev.to_json()
	assert raw.contains('"channel":"orders"')
	back := broadcast_event_from_json(raw) or { panic('must parse') }
	assert back.channel == 'orders'
	assert back.event == 'shipped'
	assert back.data == 'id:42'
	assert broadcast_event_from_json('nope') == none
	assert broadcast_event_from_json('{"a":1}') == none
}

fn test_presence_channel() {
	mut c := new_presence_channel('presence-room')
	c.join(PresenceMember{'u1', 'Amina'})
	c.join(PresenceMember{'u2', 'Bilal'})
	c.join(PresenceMember{'u1', 'Amina v2'})
	assert c.count() == 2
	assert c.member_ids() == ['u1', 'u2']
	c.leave('u1')
	assert c.count() == 1
}

fn test_redis_broadcaster_offline() {
	mut b := new_redis_broadcaster('127.0.0.1', 6379)
	assert !b.is_connected()
	mut failed := false
	b.publish(BroadcastEvent{'c', 'e', 'd'}) or { failed = true }
	assert failed
	mut bad := false
	b.publish(BroadcastEvent{'', '', ''}) or { bad = true }
	assert bad
}

fn test_redis_broadcaster_live() {
	mut b := new_redis_broadcaster('127.0.0.1', 6379)
	b.connect() or {
		// No server here: skip, do not fail.
		return
	}
	n := b.publish(BroadcastEvent{'probe', 'ping', 'x'}) or { panic(err) }
	assert n >= 0
}
