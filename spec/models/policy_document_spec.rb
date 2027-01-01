require "rails_helper"

RSpec.describe PolicyDocument do
  def template_paths = [ Rails.root.join("config/policies.yml") ]

  def template_document = described_class.find("code_of_conduct", paths: template_paths)

  def template_section(key) = template_document.sections.find { |candidate| candidate.key == key }

  def yaml_file(yaml) = Tempfile.new([ "policies", ".yml" ]).tap { |file| file.write(yaml) }.tap(&:close)

  def document_from(yaml, key: "code_of_conduct")
    file = yaml_file(yaml)
    described_class.find(key, paths: [ file.path ])
  end

  def document_with_own(yaml)
    own = yaml_file(yaml)
    described_class.find("code_of_conduct", paths: [ *template_paths, own.path ])
  end

  def with_words(locale, words)
    available = I18n.available_locales
    I18n.available_locales = available | [ locale ]
    I18n.backend.store_translations(locale, words)
    yield
  ensure
    I18n.available_locales = available
    I18n.backend.reload!
  end

  def require_code_of_conduct(value)
    allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(value)
  end

  describe "this app's own files" do
    it "names only words that exist" do
      sections = described_class.all.flat_map(&:sections)

      words = -> { sections.each { |section| [ section.heading, section.source ] } }

      expect(sections).not_to be_empty
      expect(&words).not_to raise_error
    end

    it "names every word of the code of conduct but its date", :template_only do
      listed = YAML.safe_load_file(template_paths.first).dig("code_of_conduct", "sections").values
      named = listed.flat_map { |section| section.values.flatten }

      words = I18n.t!("code_of_conduct").flat_map do |key, value|
        value.is_a?(Hash) ? value.keys.map { |child| "code_of_conduct.#{key}.#{child}" } : "code_of_conduct.#{key}"
      end

      expect(named.grep(/\Acode_of_conduct\./)).to match_array(words - [ "code_of_conduct.revised_on" ])
    end
  end

  describe ".find" do
    it "takes the key as an address spells it" do
      document = described_class.find("code-of-conduct", paths: template_paths)

      expect(document.key).to eq("code_of_conduct")
      expect(document.to_param).to eq("code-of-conduct")
    end

    it "refuses a policy the app doesn't have" do
      expect { described_class.find("nope", paths: template_paths) }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  describe "an app's own sections" do
    it "are read after the template's" do
      files = described_class::PATHS.map { |path| path.relative_path_from(Rails.root).to_s }

      expect(files).to eq(%w[config/policies.yml config/policies.local.yml])
    end

    it "replace the template's whole list and nothing else" do
      document = document_with_own(<<~YAML)
        code_of_conduct:
          agreement: false
          sections:
            kitchen: { heading: code_of_conduct.expected.heading }
      YAML

      expect(document.sections.map(&:key)).to eq(%w[kitchen])
      expect(document.asks_for_agreement?).to be(true)
    end

    it "change nothing when the file holds only a comment" do
      document = document_with_own("# nothing of our own\n")

      expect(document.sections.map(&:key)).to eq(template_document.sections.map(&:key))
      expect(document.asks_for_agreement?).to be(true)
    end

    it "can't add a policy the template doesn't have" do
      expect { document_with_own("house_rules: { sections: {} }") }
        .to raise_error(ArgumentError, /house_rules.*can't add its own policy yet/)
    end

    it "must list sections for a policy it names" do
      expect { document_with_own("code_of_conduct:") }.to raise_error(KeyError, /sections/)
      expect { document_with_own("code_of_conduct: { agreement: false }") }.to raise_error(KeyError, /sections/)
    end
  end

  describe "the code of conduct" do
    it "has its title and asks people to agree" do
      document = template_document

      expect(document.title).to eq(I18n.t("policy_documents.code_of_conduct.title"))
      expect(document.asks_for_agreement?).to be(true)
    end

    it "has five sections in order" do
      sections = template_document.sections

      expect(sections.map(&:key)).to eq(%w[about expected unacceptable reporting consequences])
      expect(sections.first.heading).to eq(I18n.t("policy_documents.code_of_conduct.about"))
    end
  end

  describe "a section's source" do
    it "uses the words the app already shows" do
      section = template_section("expected")

      expect(section.source).to include("<li>#{ERB::Util.html_escape(I18n.t("code_of_conduct.expected.respect"))}</li>")
    end

    it "leaves markers for the app's name and the operator's contact" do
      section = template_section("reporting")

      source = section.source

      expect(source).to include("<p>#{I18n.t("code_of_conduct.reporting.reach_html", contact: "{operator_contact}")}</p>")
      expect(source).to include(ERB::Util.html_escape(I18n.t("code_of_conduct.reporting.body", app_name: "{app_name}")))
    end

    it "escapes plain words and keeps _html words as written" do
      document = document_from(<<~YAML)
        code_of_conduct:
          sections:
            expected: { heading: spec_words.heading, paragraphs: [spec_words.plain, spec_words.rich_html] }
      YAML

      with_words(:en, spec_words: { plain: "<b>Salt</b>", rich_html: "<b>Pepper</b>" }) do
        expect(document.sections.first.source).to eq("<p>&lt;b&gt;Salt&lt;/b&gt;</p><p><b>Pepper</b></p>")
      end
    end

    it "takes a key that holds an array of items" do
      document = document_from(<<~YAML)
        code_of_conduct:
          sections:
            expected: { heading: spec_words.heading, list: [spec_words.items] }
      YAML

      with_words(:en, spec_words: { items: [ "One for %{app_name}", "Two" ] }) do
        expect(document.sections.first.source).to eq("<ul><li>One for {app_name}</li><li>Two</li></ul>")
      end
    end

    it "shows each kind of words in the order written, numbering a numbered list" do
      document = document_from(<<~YAML)
        code_of_conduct:
          sections:
            expected:
              heading: spec_words.heading
              numbered: [spec_words.first]
              paragraphs: [spec_words.second]
      YAML

      with_words(:en, spec_words: { first: "First", second: "Second" }) do
        expect(document.sections.first.source).to eq("<ol><li>First</li></ol><p>Second</p>")
      end
    end

    it "fails on a word that doesn't exist" do
      document = document_from(<<~YAML)
        code_of_conduct:
          sections:
            expected: { heading: code_of_conduct.nowhere, paragraphs: [code_of_conduct.nowhere] }
      YAML

      section = document.sections.first

      expect { section.heading }.to raise_error(I18n::MissingTranslationData)
      expect { section.source }.to raise_error(I18n::MissingTranslationData)
    end

    it "reads the default locale while another is active" do
      section = template_section("expected")
      english = section.source
      heading = section.heading

      with_words(:fr, code_of_conduct: { expected: { heading: "Attentes", respect: "Respect" } }) do
        I18n.with_locale(:fr) do
          expect(section.source).to eq(english)
          expect(section.heading).to eq(heading)
        end
      end
    end
  end

  describe "#available?" do
    it "follows the setting for the code of conduct" do
      require_code_of_conduct(false)
      expect(template_document.available?).to be(false)

      require_code_of_conduct(true)
      expect(template_document.available?).to be(true)
    end

    it "is true for any other policy" do
      require_code_of_conduct(false)
      document = document_from("privacy: { sections: {} }", key: "privacy")

      expect(document.available?).to be(true)
    end
  end

  describe "#standard_agreement_since" do
    it "is the start of the day the code of conduct was last revised" do
      since = template_document.standard_agreement_since

      expect(since).to eq(User.code_of_conduct_revised_on.in_time_zone.beginning_of_day)
    end

    it "is nil when that isn't a date" do
      with_words(:en, code_of_conduct: { revised_on: "soon" }) do
        expect(template_document.standard_agreement_since).to be_nil
      end
    end

    it "is nil for any other policy" do
      document = document_from("privacy: { sections: {} }", key: "privacy")

      expect(document.standard_agreement_since).to be_nil
    end
  end
end
