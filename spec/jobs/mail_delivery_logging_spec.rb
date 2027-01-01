require "rails_helper"

RSpec.describe "What a queued email writes to the log" do
  def logged_while
    lines = StringIO.new
    original = ActiveJob::Base.logger
    ActiveJob::Base.logger = ActiveSupport::Logger.new(lines)
    yield
    lines.string
  ensure
    ActiveJob::Base.logger = original
  end

  it "leaves out the address and the sign-in link's code" do
    lines = logged_while do
      MagicLinkMailer.sign_in_link("ada@example.com", "a-working-code").deliver_later
    end

    expect(lines).to include("Enqueued ActionMailer::MailDeliveryJob")
    expect(lines).not_to include("ada@example.com")
    expect(lines).not_to include("a-working-code")
  end

  it "leaves them out when the email is sent" do
    create(:user, email_address: "ada@example.com")

    lines = logged_while do
      MagicLinkMailer.sign_in_link("ada@example.com", "a-working-code").deliver_later
      perform_enqueued_jobs
    end

    expect(lines).to include("Performed ActionMailer::MailDeliveryJob")
    expect(lines).not_to include("ada@example.com")
    expect(lines).not_to include("a-working-code")
  end
end
