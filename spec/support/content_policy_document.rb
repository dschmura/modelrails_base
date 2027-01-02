# A second policy that asks for agreement, short and the same whatever the app's own says.
module ContentPolicyDocument
  def add_content_policy(**options)
    @content_policy_has_words = true
    I18n.backend.store_translations(I18n.default_locale, content_policy_words: {
      title: "What you post", ownership: "Who owns it", yours: "It stays yours."
    })
    allow(PolicyDocument).to receive(:all).and_wrap_original do |all, **paths|
      all.call(**paths).reject { it.key == "content" } + [ PolicyDocument.new("content", content_description(options)) ]
    end
  end

  private

  def content_description(options)
    { "title" => "content_policy_words.title", "agreement" => true, **options.stringify_keys, "sections" => {
      "ownership" => { "heading" => "content_policy_words.ownership", "paragraphs" => [ "content_policy_words.yours" ] }
    } }
  end
end

RSpec.configure do |config|
  config.include ContentPolicyDocument
  config.after { I18n.backend.reload! if @content_policy_has_words }
end
