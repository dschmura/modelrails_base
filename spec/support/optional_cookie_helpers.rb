# The template sets no cookie people can refuse, so an example that needs one lists it here.
module OptionalCookieHelpers
  def list_optional_cookie(name: :visits, category: :analytics)
    cookie = { category:, reason: "counts visits", words: name.to_s, lasts: 30.days }
    listed = Rails.application.config.cookie_classification.merge(name => cookie)
    allow(Rails.application.config).to receive(:cookie_classification).and_return(listed)
    say_what_the_cookie_is_for(name)
  end

  private

  def say_what_the_cookie_is_for(name)
    @optional_cookie_has_words = true
    words = { purpose: "Counts visits", lasts: "%{time}" }
    I18n.backend.store_translations(I18n.default_locale, cookie_list: { cookies: { name => words } })
  end
end

RSpec.configure do |config|
  config.include OptionalCookieHelpers
  config.after { I18n.backend.reload! if @optional_cookie_has_words }
end
