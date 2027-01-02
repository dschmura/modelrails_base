require "rails_helper"

RSpec.describe "The cookies page's words", type: :model do
  # The template's own list, whatever an app replaces it with.
  def document = PolicyDocument.find("cookies", paths: [ Rails.root.join("config/policies.yml") ])

  def text_of(html) = Nokogiri::HTML5.fragment(html).css("p").map(&:text)

  def words_shown = document.standard_version.shown_sections.to_h { |section| [ section["key"], text_of(section["html"]) ] }

  def words(key) = I18n.t("cookie_policy.#{key}")

  def words_that_never_change
    {
      "about" => [ words("about.body") ],
      "browser" => [ words("browser.drafts"), words("browser.help_pages") ],
      "players" => [ words("players.body") ]
    }
  end

  it "say what the cookies aren't used for while there is none to refuse" do
    list_only_necessary_cookies

    said = words_shown

    expect(said).to eq(words_that_never_change.merge("list" => [ words("list.only_needed") ], "choices" => [ words("choices.browser") ]))
  end

  it "say how to refuse a cookie, and change your mind, once there is one" do
    list_optional_cookie

    said = words_shown

    expect(said).to eq(words_that_never_change.merge(
      "list" => [ words("list.optional") ], "choices" => [ words("choices.browser"), words("choices.change") ]
    ))
  end

  it "call the button by the name it has at the bottom of a page" do
    expect(words("choices.change")).to include("“#{I18n.t("footer.cookie_settings")}”")
  end

  it "come in order, each under its heading, with the table in one section" do
    sections = document.sections

    expect(sections.map(&:heading)).to eq(%w[about list browser players choices].map { words("#{it}.heading") })
    expect(sections.select(&:table).map(&:key)).to eq(%w[list])
  end

  it "promise nothing and never ask anyone to agree" do
    expect(document.sections.select(&:promise?)).to be_empty
    expect(document.asks_for_agreement?).to be(false)
  end

  it "are all on the page", :template_only do
    listed = YAML.safe_load_file(Rails.root.join("config/policies.yml")).dig("cookies", "sections").values
    named = listed.flat_map { it.values_at("heading", "paragraphs").flatten }.map { it.is_a?(Hash) ? it["words"] : it }

    written = I18n.t!("cookie_policy").except(:title).flat_map { |section, texts| texts.keys.map { |text| "cookie_policy.#{section}.#{text}" } }

    expect(named).to match_array(written)
  end
end
