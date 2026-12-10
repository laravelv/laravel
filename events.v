module laravel

// EventFn is a typed event handler.
pub type EventFn[T] = fn (&Application, T)

// Events is a simple typed event dispatcher.
pub struct Events {
mut:
	listeners map[string][]voidptr
}

pub fn new_events() Events {
	return Events{
		listeners: map[string][]voidptr{}
	}
}

pub fn (mut e Events) listen[T](handler fn (&Application, T)) {
	key := service_key[T]()
	ptr := voidptr(handler)
	// NOTE: indexed push (`e.listeners[key] << ptr`) does not compile on
	// stock V 0.5.3 (pointer-containing map access needs `or {}`), so the
	// list is copied out and stored back explicitly.
	if key in e.listeners {
		mut arr := e.listeners[key] or { []voidptr{} }
		arr << ptr
		e.listeners[key] = arr
	} else {
		e.listeners[key] = [ptr]
	}
}

pub fn (e Events) dispatch[T](app &Application, event T) {
	key := service_key[T]()
	if ptrs := e.listeners[key] {
		for ptr in ptrs {
			cb := EventFn[T](ptr)
			cb(app, event)
		}
	}
}
