module laravel

import crypto.hmac
import crypto.sha256
import db.redis
import encoding.base64
import os
import x.json2

// Broadcasting: channel authorization + event fan-out.
//
// This module is the COMPLETE server-side contract; the thin WebSocket
// transport lives in `laravelv/broadcasting` (standalone) and `websocket.v`
// here. Do not treat a bare WebSocket server as a broadcasting platform:
// without channel auth, any client subscribes to anything, and without
// fan-out, events never leave the process.
//
// Model (Pusher-protocol subset):
// - public channels: anyone may subscribe, no auth.
// - `private-*`: subscriber must present a valid auth reply.
// - `presence-*`: private + member identity tracked in the channel.
// - auth reply: `{"auth": "<key>:<sig>"}` where
//   `sig = HMAC-SHA256(secret, socket_id:channel)` (base64url).
// - private ownership: `private-user.<id>` subscribes only with a token
//   whose subject is `<id>` (prevents id swapping).
//
// Multi-process: `RedisBroadcaster` publishes events; every app instance
// subscribes and pushes to its own socket clients. Single-process apps can
// fan out via `StringBus` (see `events_bus.v`).

// BroadcastConfig carries the app key/secret used to sign auth replies.
// Load the secret from the environment in production; never commit it.
pub struct BroadcastConfig {
pub:
	app_key    string
	app_secret string
}

// broadcast_config_from_env reads LARAVEL_V_BROADCAST_KEY/SECRET.
pub fn broadcast_config_from_env() BroadcastConfig {
	return BroadcastConfig{
		app_key:    os.getenv('LARAVEL_V_BROADCAST_KEY')
		app_secret: os.getenv('LARAVEL_V_BROADCAST_SECRET')
	}
}

// sign builds `<key>:<sig>` for a socket/channel pair.
pub fn (c BroadcastConfig) sign(socket_id string, channel string) string {
	if c.app_key == '' || c.app_secret == '' || socket_id == '' || channel == '' {
		return ''
	}
	mac := hmac.new(c.app_secret.bytes(), '${socket_id}:${channel}'.bytes(), sha256.sum,
		sha256.block_size)
	return '${c.app_key}:${base64.url_encode(mac)}'
}

// verify constant-time checks an auth reply for the pair.
pub fn (c BroadcastConfig) verify(socket_id string, channel string, auth_reply string) bool {
	expected := c.sign(socket_id, channel)
	if expected == '' || auth_reply == '' {
		return false
	}
	return hmac.equal(expected.bytes(), auth_reply.bytes())
}

// channel_kind classifies a channel name.
pub enum ChannelKind {
	public
	private
	presence
}

// channel_kind_of maps names to kinds (`presence-` wins over `private-`
// when both prefixes appear — explicit is better than clever).
pub fn channel_kind_of(channel string) ChannelKind {
	if channel.starts_with('presence-') {
		return .presence
	}
	if channel.starts_with('private-') {
		return .private
	}
	return .public
}

// ChannelAuthRequest is the normalized `/broadcasting/auth` input.
pub struct ChannelAuthRequest {
pub:
	socket_id    string
	channel_name string
}

// authorize_channel enforces the channel contract and returns the auth
// reply, or none when forbidden. Public channels need no token and return
// none (subscribe directly). Private/presence channels require a configured
// secret; user verification is `authorize_private_token`.
pub fn authorize_channel(cfg BroadcastConfig, req ChannelAuthRequest) ?string {
	if req.socket_id == '' || req.channel_name == '' {
		return none
	}
	match channel_kind_of(req.channel_name) {
		.public {
			return none
		}
		.private, .presence {
			if cfg.app_secret == '' {
				return none
			}
			// The bearer token travels out-of-band (header/query); the
			// reply signs the socket instead of echoing the token.
			return cfg.sign(req.socket_id, req.channel_name)
		}
	}
}

// authorize_private_token combines token verification with channel rules:
// verifies the bearer token, enforces `private-user.<id>` ownership, then
// signs. Returns none when any step fails.
pub fn authorize_private_token(cfg BroadcastConfig, req ChannelAuthRequest, bearer string, auth &Auth) ?string {
	user := auth.verify_token(bearer) or { return none }
	if req.channel_name.starts_with('private-user.') {
		want := req.channel_name.all_after('private-user.')
		if want == '' || want != user {
			return none
		}
	}
	return authorize_channel(cfg, req)
}

// BroadcastEvent is the fan-out envelope: JSON-serialized on Redis and on
// the wire (`{"channel","event","data"}`).
pub struct BroadcastEvent {
pub:
	channel string
	event   string
	data    string
}

// to_json serializes the envelope.
pub fn (e BroadcastEvent) to_json() string {
	return json2.encode({
		'channel': e.channel
		'event':   e.event
		'data':    e.data
	}, json2.EncoderOptions{})
}

// broadcast_event_from_json parses an envelope, or none on corrupt input.
pub fn broadcast_event_from_json(raw string) ?BroadcastEvent {
	m := json2.decode[map[string]string](raw, json2.DecoderOptions{}) or {
		return none
	}
	channel := m['channel'] or { '' }
	event := m['event'] or { '' }
	if channel == '' || event == '' {
		return none
	}
	return BroadcastEvent{channel, event, m['data'] or { '' }}
}

// PresenceMember is one occupant of a presence channel.
pub struct PresenceMember {
pub:
	user_id   string
	user_info string
}

// PresenceChannel tracks occupants in memory (single-process). Back it with
// Redis sets for multi-process presence.
pub struct PresenceChannel {
pub:
	name string
mut:
	members map[string]PresenceMember
}

// new_presence_channel creates an empty channel.
pub fn new_presence_channel(name string) PresenceChannel {
	return PresenceChannel{
		name:    name
		members: map[string]PresenceMember{}
	}
}

// join adds a member (idempotent).
pub fn (mut c PresenceChannel) join(member PresenceMember) {
	c.members[member.user_id] = member
}

// leave removes a member.
pub fn (mut c PresenceChannel) leave(user_id string) {
	c.members.delete(user_id)
}

// count returns occupants.
pub fn (c PresenceChannel) count() int {
	return c.members.len
}

// member_ids returns sorted occupant ids.
pub fn (c PresenceChannel) member_ids() []string {
	mut out := c.members.keys()
	out.sort()
	return out
}

// RedisBroadcaster publishes envelopes to `prefix + channel` so every app
// instance behind Redis receives them. Subscribe with `db.redis`
// `connect_pubsub` + `psubscribe(prefix + '*')`, then push to local socket
// clients. Publish returns the subscriber count (a live round trip).
pub struct RedisBroadcaster {
pub:
	prefix string = 'laravelv:'
pub mut:
	host string = '127.0.0.1'
	port int    = 6379
mut:
	conn      redis.DB
	connected bool
}

// new_redis_broadcaster creates a disconnected broadcaster.
pub fn new_redis_broadcaster(host string, port int) RedisBroadcaster {
	return RedisBroadcaster{
		host: host
		port: port
	}
}

// connect dials Redis.
pub fn (mut b RedisBroadcaster) connect() ! {
	mut db := redis.connect(redis.Config{
		host: b.host
		port: u16(b.port)
	})!
	b.conn = db
	b.connected = true
}

// is_connected reports whether `connect` succeeded.
pub fn (b RedisBroadcaster) is_connected() bool {
	return b.connected
}

// publish fans one envelope out. Fails closed when disconnected.
pub fn (mut b RedisBroadcaster) publish(ev BroadcastEvent) !i64 {
	if !b.connected {
		return error('broadcaster: not connected')
	}
	if ev.channel == '' || ev.event == '' {
		return error('broadcaster: channel and event are required')
	}
	return b.conn.publish('${b.prefix}${ev.channel}', ev.to_json())
}
