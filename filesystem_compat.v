module laravel

import laravelv.filesystem

// Compatibility layer for the filesystem split: laravelv.filesystem is
// canonical. These aliases keep laravel.Filesystem and laravel.S3Filesystem
// working for the uploads and tests that already use them.

// Filesystem is the jailed local-disk filesystem.
pub type Filesystem = filesystem.Filesystem

// S3Config configures the S3 driver.
pub type S3Config = filesystem.S3Config

// S3Filesystem is the S3-backed filesystem.
pub type S3Filesystem = filesystem.S3Filesystem

// new_filesystem creates a local filesystem rooted at root.
pub fn new_filesystem(root string) Filesystem {
	return filesystem.new_filesystem(root)
}

// new_s3_filesystem creates an S3 filesystem from explicit settings.
pub fn new_s3_filesystem(config S3Config) &S3Filesystem {
	return filesystem.new_s3_filesystem(config)
}

// new_s3_filesystem_from_env creates an S3 filesystem from the environment.
pub fn new_s3_filesystem_from_env() &S3Filesystem {
	return filesystem.new_s3_filesystem_from_env()
}
