# frozen_string_literal: true

require "rails_helper"

# #714: every cookie the app itself sets is classified once, next to Biscuit's
# consent categories, and the docs list the same set. A new cookie must land
# in both, with its category and reason.
RSpec.describe "Cookie classification" do
  def classification = Rails.application.config.cookie_classification

  def app_name = Rails.application.railtie_name.chomp("_application")

  # The doc names Rails' default session key by pattern (railties' setup_default_session_store).
  def security_doc_for_app(name)
    File.read(Rails.root.join("app/docs/developer/security.md")).gsub("`_<app_name>_session`", "`_#{name}_session`")
  end

  it "classifies exactly the cookies the app sets, each in its category" do
    rails_session_cookie = Rails.application.config.session_options[:key].to_sym
    consent_cookie = Biscuit.configuration.cookie_name.to_sym

    expect(classification.transform_values { |cookie| cookie.fetch(:category) }).to eq(
      session_id: :necessary,
      rails_session_cookie => :necessary,
      consent_cookie => :necessary,
      theme: :necessary,
      sidebar_collapsed: :necessary,
      markdowndocs_mode: :necessary
    )
    classification.each_value { |v| expect(v.fetch(:reason)).to be_present }
  end

  it "is mirrored in the security doc" do
    doc = security_doc_for_app(app_name)

    classification.each_key { |name| expect(doc).to include("`#{name}`") }
  end

  it "still lists the session cookie after a fork renames the app" do
    doc = security_doc_for_app("my_app")

    expect(doc).to include("`_my_app_session`")
  end
end
