module laravel

import os

// Live backend tests. Each runs ONLY when its environment target is set
// (CI services job); otherwise it skips without failing. This keeps the
// default suite portable while the services job gets real verification.
//
// SMTP catcher (Mailpit/MailHog):
//   LARAVEL_V_SMTP_TEST_HOST=127.0.0.1 LARAVEL_V_SMTP_TEST_PORT=1025
// S3-compatible endpoint (MinIO):
//   S3_TEST_ENDPOINT=http://127.0.0.1:9000 S3_TEST_BUCKET=laravelv-test
//   S3_TEST_KEY=minioadmin S3_TEST_SECRET=minioadmin S3_TEST_REGION=us-east-1

fn test_smtp_live_delivery() {
	host := os.getenv('LARAVEL_V_SMTP_TEST_HOST')
	if host == '' {
		return
	}
	mut port := os.getenv('LARAVEL_V_SMTP_TEST_PORT').int()
	if port <= 0 {
		port = 1025
	}
	smtp := new_smtp_mailer(SmtpConfig{
		host: host
		port: port
		from: 'test@example.com'
	})
	mut m := new_mailable('to@example.com', 'live test', 'hello')
	m.html('<b>hello</b>')
	m.cc << 'cc@example.com'
	smtp.send(m) or { panic('live SMTP delivery must succeed against the catcher: ${err}') }
}

fn test_s3_live_roundtrip() {
	endpoint := os.getenv('S3_TEST_ENDPOINT')
	if endpoint == '' {
		return
	}
	mut bucket := os.getenv('S3_TEST_BUCKET')
	if bucket == '' {
		bucket = 'laravelv-test'
	}
	mut s3fs := new_s3_filesystem(S3Config{
		endpoint: endpoint
		bucket:   bucket
		key:      os.getenv('S3_TEST_KEY')
		secret:   os.getenv('S3_TEST_SECRET')
		region:   os.getenv('S3_TEST_REGION')
	})
	key := 'live/roundtrip.txt'
	s3fs.put(key, 'live-bytes') or { panic('live S3 put must succeed: ${err}') }
	assert s3fs.exists(key)
	assert (s3fs.size(key) or { -1 }) == i64('live-bytes'.len)
	assert (s3fs.get(key) or { '' }) == 'live-bytes'
	listed := s3fs.list('live/', 10) or { panic(err) }
	assert key in listed
	s3fs.delete(key) or { panic(err) }
	assert !s3fs.exists(key)
}
