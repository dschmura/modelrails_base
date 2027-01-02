# A policy whose sections offer several wordings, in place of the cookies policy, whose page then shows it.
module WordingsPolicyDocument
  def add_policy_with_wordings(**options)
    store_wordings_words
    allow(PolicyDocument).to receive(:all).and_wrap_original do |all, **paths|
      all.call(**paths).reject { it.key == "cookies" } + [ PolicyDocument.new("cookies", wordings_description(options)) ]
    end
  end

  def wordings_words(key, **values) = I18n.t("wordings_policy_words.#{key}", **values)

  def reword_wording(key, words)
    I18n.backend.store_translations(I18n.default_locale, wordings_policy_words: { key => words })
  end

  private

  def store_wordings_words
    @wordings_policy_has_words = true
    I18n.backend.store_translations(I18n.default_locale, wordings_policy_words: {
      title: "Sharing", use: "What we may do with it", app_only: "Only what the app needs", app_only_text: "We store what you post.",
      app_only_more: "Nothing else.", ask: "Ask each time", ask_text: "%{app_name} asks you first.",
      age: "How old you have to be", age_note: "Nobody checks anyone's age.", thirteen: "13", thirteen_text: "Be at least 13 to use %{app_name}.",
      sixteen: "16", sixteen_text: "Be at least 16 to use %{app_name}.", leaving: "When you leave", leaving_text: "What you posted stays."
    })
  end

  def wordings_description(options)
    { "title" => "wordings_policy_words.title", **options.stringify_keys, "sections" => {
      "use" => { "heading" => "wordings_policy_words.use", "wordings" => {
        "app_only" => wording("app_only", "app_only_text").merge("list" => [ "wordings_policy_words.app_only_more" ]), "ask" => wording("ask", "ask_text")
      } },
      "age" => { "heading" => "wordings_policy_words.age", "pick" => true, "note" => "wordings_policy_words.age_note", "wordings" => {
        "thirteen" => wording("thirteen", "thirteen_text"), "sixteen" => wording("sixteen", "sixteen_text")
      } },
      "leaving" => { "heading" => "wordings_policy_words.leaving", "paragraphs" => [ "wordings_policy_words.leaving_text" ] }
    } }
  end

  def wording(label, *paragraphs)
    { "label" => "wordings_policy_words.#{label}", "paragraphs" => paragraphs.map { "wordings_policy_words.#{it}" } }
  end
end

RSpec.configure do |config|
  config.include WordingsPolicyDocument
  config.after { I18n.backend.reload! if @wordings_policy_has_words }
end
