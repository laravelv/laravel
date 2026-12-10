module laravel

import laravelv.broadcast

// Compatibility layer for the WebSocket split: laravelv.broadcast owns
// the server. Broadcasting protocol helpers stay in broadcasting.v.

// WebSocketServer is the canonical WebSocket server.
pub type WebSocketServer = broadcast.WebSocketServer

// new_websocket_server creates a server on a port and route.
pub fn new_websocket_server(port int, route string) WebSocketServer {
	return broadcast.new_websocket_server(port, route)
}
