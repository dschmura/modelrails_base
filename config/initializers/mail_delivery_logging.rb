# An email's arguments can hold an address and a working sign-in link, and Rails logs them by default.
Rails.application.config.after_initialize { ActionMailer::MailDeliveryJob.log_arguments = false }
