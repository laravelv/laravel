module laravel

// SQSQueue: EXPLICITLY UNSUPPORTED transport.
//
// There is no maintained V AWS SDK/SQS client in this toolchain, and no SQS
// endpoint is asserted anywhere in CI — so this type MUST NOT be used for
// delivery. It exists only so configuration code referencing SQS keeps
// compiling while telling the truth at runtime:
//
// - `is_supported()` is always false,
// - `support_status()` explains why,
// - `push` records into the in-memory `Queue` ONLY as a test double and
//   loudly documents that nothing leaves the process.
//
// For durable queues use `DbQueue` (SQLite) or `RedisJobQueue` (Redis).
// When a real SQS transport lands, it must implement actual
// SendMessage/ReceiveMessage/DeleteMessage semantics with visibility
// timeouts and dead-letter queues — and this notice goes away with it.
pub struct SQSQueue {
	Queue
pub mut:
	region    string = 'us-east-1'
	queue_url string
}

// new_sqs_queue creates the (unsupported) SQS shape.
pub fn new_sqs_queue() SQSQueue {
	return SQSQueue{
		Queue: new_queue()
	}
}

// is_supported always reports false: SQS transport is not implemented.
pub fn (q SQSQueue) is_supported() bool {
	_ = q
	return false
}

// support_status explains the SQS gap and the supported alternatives.
pub fn (q SQSQueue) support_status() string {
	return 'unsupported: no SQS transport in this toolchain (no AWS client, no endpoint asserted in CI); use DbQueue (SQLite) or RedisJobQueue (Redis) for durable queues'
}
