module laravel

import laravelv.mail

// Compatibility layer for the mail split: laravelv.mail is canonical. These
// aliases and wrappers keep laravel.Mailable, laravel.MailerService and the
// driver constructors working without a mirrored copy.

// MailAttachment is a file attached to a mailable.
pub type MailAttachment = mail.MailAttachment

// Mailable is one outgoing message.
pub type Mailable = mail.Mailable

// MailDriver sends a mailable.
pub type MailDriver = mail.MailDriver

// LogMailer writes mail to a log file.
pub type LogMailer = mail.LogMailer

// SmtpConfig configures the SMTP driver.
pub type SmtpConfig = mail.SmtpConfig

// SmtpMailer delivers mail over SMTP.
pub type SmtpMailer = mail.SmtpMailer

// MailFake records mail in tests.
pub type MailFake = mail.MailFake

// MailerService is the application-facing mailer.
pub type MailerService = mail.MailerService

// new_mailable builds a mailable.
pub fn new_mailable(to string, subject string, body string) Mailable {
	return mail.new_mailable(to, subject, body)
}

// new_log_mailer builds the file-backed driver.
pub fn new_log_mailer(path string) LogMailer {
	return mail.new_log_mailer(path)
}

// new_smtp_mailer builds the SMTP driver.
pub fn new_smtp_mailer(config SmtpConfig) SmtpMailer {
	return mail.new_smtp_mailer(config)
}

// new_mail_fake builds the test double.
pub fn new_mail_fake() MailFake {
	return mail.new_mail_fake()
}

// new_mailer_service wraps a driver.
pub fn new_mailer_service(driver MailDriver) MailerService {
	return mail.new_mailer_service(driver)
}
