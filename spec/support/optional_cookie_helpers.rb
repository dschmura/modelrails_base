# An app may list a cookie people can refuse or not, so an example that needs it one way says which.
module OptionalCookieHelpers
  def list_optional_cookie(name: :visits, category: :analytics)
    cookie = { category:, reason: "counts visits", words: name.to_s, lasts: 30.days }
    use_cookie_list(Rails.application.config.cookie_classification.merge(name => cookie))
    say_what_the_cookie_is_for(name)
  end

  def list_only_necessary_cookies
    use_cookie_list(Rails.application.config.cookie_classification.select { |_name, cookie| cookie[:category] == :necessary })
  end

  private

  def use_cookie_list(cookies)
    allow(Rails.application.config).to receive(:cookie_classification).and_return(cookies)
  end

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
