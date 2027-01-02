# An app's own list of sections can be anything, so examples say which cookies policy they read.
module CookiesPolicyDocument
  def show_template_sections
    allow(PolicyDocument).to receive(:all).and_wrap_original { |all| all.call(paths: [ Rails.root.join("config/policies.yml") ]) }
  end

  def cookie_words(key) = I18n.t("cookie_policy.#{key}")

  # A short policy of its own, whose second section, "list", has the table.
  def add_cookies_policy(words_after_table: true)
    @cookies_policy_has_words = true
    I18n.backend.store_translations(I18n.default_locale, cookies_policy_words: {
      title: "Cookies", about: "What cookies are", note: "A small note.", list: "The list", after: "None of these follow you."
    })
    allow(PolicyDocument).to receive(:all).and_wrap_original do |all, **options|
      all.call(**options).reject { it.key == "cookies" } + [ PolicyDocument.new("cookies", cookies_description(words_after_table)) ]
    end
  end

  private

  def cookies_description(words_after_table)
    after = words_after_table ? { "paragraphs" => [ "cookies_policy_words.after" ] } : {}
    { "title" => "cookies_policy_words.title", "sections" => {
      "about" => { "heading" => "cookies_policy_words.about", "paragraphs" => [ "cookies_policy_words.note" ] },
      "list" => { "heading" => "cookies_policy_words.list", "table" => "cookies", **after }
    } }
  end
end

RSpec.configure do |config|
  config.include CookiesPolicyDocument
  config.after { I18n.backend.reload! if @cookies_policy_has_words }
end
