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

  def switch_code_of_conduct(value)
    allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(value)
  end

  describe "this app's own files" do
    it "names only words that exist" do
      sections = described_class.all.flat_map(&:sections)

      words = -> { sections.each { |section| [ section.heading, section.note, section.choices.map { [ section.label(it), section.source(it) ] } ] } }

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
      expect(document.title).to eq(template_document.title)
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
      [ "", " { agreement: false }", " house rules", " { sections: [kitchen] }" ].each do |entry|
        expect { document_with_own("code_of_conduct:#{entry}") }
          .to raise_error(ArgumentError, /code_of_conduct, needs sections/), entry.inspect
      end
    end

    it "must give each section a heading and its words in lists" do
      wrong = {
        "" => /needs a heading/,
        " words" => /needs a heading/,
        " { paragraphs: [] }" => /needs a heading/,
        " { heading: spec_words.a, paragraphs: spec_words.b }" => /paragraphs needs a list/,
        " { heading: spec_words.a, wordings: { a: { label: spec_words.a, list: spec_words.b }, b: { label: spec_words.b, list: [] } } }" =>
          /wordings: a: list needs a list/
      }

      wrong.each do |section, reason|
        expect { document_with_own("code_of_conduct: { sections: { kitchen:#{section} } }") }
          .to raise_error(ArgumentError, /code_of_conduct, kitchen: .*#{reason.source}/), section.inspect
      end
    end

    it "must be YAML with policies by name" do
      expect { document_with_own("- code_of_conduct") }.to raise_error(ArgumentError, /policies by name/)
    end
  end

  describe "the code of conduct" do
    it "has its title and asks people to agree" do
      document = template_document

      expect(document.title).to eq(I18n.t("code_of_conducts.show.title"))
      expect(document.asks_for_agreement?).to be(true)
    end

    it "keeps the name an app gave it" do
      with_words(I18n.default_locale, code_of_conducts: { show: { title: "House rules" } }) do
        expect(template_document.title).to eq("House rules")
      end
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

  describe "what a section says about itself" do
    def privacy_with(section) = document_from("privacy: { sections: { kept: { heading: spec_words.kept, paragraphs: [spec_words.gone]#{section} } } }", key: "privacy")

    it "is a setting it carries, or that it is a promise, and is neither unless it says so" do
      sections = [ "", ", setting: deleted_after", ", promise: true", ", promise: false" ].map { privacy_with(it).sections.sole }

      expect(sections.map(&:setting)).to eq([ nil, "deleted_after", nil, nil ])
      expect(sections.map(&:promise?)).to eq([ false, false, true, false ])
    end

    it "never reaches its words" do
      with_words(:en, spec_words: { kept: "Kept", gone: "Gone." }) do
        section = privacy_with(", setting: deleted_after, promise: true").sections.sole

        expect([ section.heading, section.source ]).to eq([ "Kept", "<p>Gone.</p>" ])
      end
    end

    it "is refused when the app doesn't know it, naming the policy and the section" do
      [ "colour: red", "setting: theme", "promise: maybe", "setting: ", "needs: ", "needs: true", "table: visitors", "table: " ].each do |unknown|
        expect { privacy_with(", #{unknown}") }.to raise_error(ArgumentError, /privacy.*kept.*#{unknown[/\w+/]}/), unknown
      end
    end

    it "is taken from an app's own list too" do
      document = document_with_own("code_of_conduct: { sections: { kitchen: { heading: code_of_conduct.expected.heading, promise: true } } }")

      expect(document.sections.sole).to be_promise
    end
  end

  describe "a section with a table" do
    def cookies_document = document_from(<<~YAML, key: "cookies")
      cookies:
        title: spec_words.title
        sections:
          about: { heading: spec_words.about, paragraphs: [spec_words.small_note] }
          list: { heading: spec_words.list, table: cookies }
    YAML

    def with_cookie_words
      words = { title: "Cookies", about: "What cookies are", small_note: "A small note.", list: "The list" }
      with_words(I18n.default_locale, spec_words: words) { yield cookies_document }
    end

    it "says which one, and needs no words" do
      with_cookie_words do |document|
        expect(document.sections.map(&:table)).to eq([ nil, "cookies" ])
        expect(document.sections.last.source).to eq("")
      end
    end

    it "can't also be a promise, which would hide the table until someone publishes it" do
      yaml = ->(promise) { "cookies: { sections: { list: { heading: spec_words.list, table: cookies, promise: #{promise} } } }" }

      expect { document_from(yaml.(true), key: "cookies") }.to raise_error(ArgumentError, /cookies, list: .*table.*promise/)
      expect(document_from(yaml.(false), key: "cookies").sections.sole.table).to eq("cookies")
    end

    it "holds the app's cookies while nothing is published, and no other section does" do
      with_cookie_words do |document|
        about, list = document.standard_version.sections

        expect(list).to include("heading" => "The list", "html" => "", "rows" => CookieList.rows)
        expect(about).not_to have_key("rows")
      end
    end

    it "keeps the cookies of the day it is published" do
      with_cookie_words do |document|
        listed = CookieList.rows
        PolicyEdit.start(document).to_version.update!(published_at: Time.current)
        list_optional_cookie

        about, list = PolicyVersion.current("cookies").sections

        expect(list["rows"]).to eq(listed)
        expect(CookieList.rows).not_to eq(listed)
        expect(about).not_to have_key("rows")
      end
    end
  end

  describe "a promise" do
    def with_a_promise
      document = document_from(<<~YAML, key: "privacy")
        privacy:
          title: spec_words.title
          sections:
            kept: { heading: spec_words.kept, paragraphs: [spec_words.gone] }
            sold: { heading: spec_words.sold, paragraphs: [spec_words.never], promise: true }
      YAML
      words = { title: "Privacy", kept: "Kept", gone: "Gone.", sold: "Sold", never: "%{app_name} never sells it." }
      with_words(I18n.default_locale, spec_words: words) { yield document }
    end

    it "isn't shown while nothing is published, nor are its facts mentioned" do
      with_a_promise do |document|
        version = document.standard_version

        expect(version.shown_sections.pluck("heading")).to eq([ "Kept" ])
        expect(version.facts).to be_empty
      end
    end

    it "is offered to the operator, and shown once they publish it" do
      with_a_promise do |document|
        version = PolicyEdit.start(document).to_version

        expect(version.shown_sections.pluck("heading")).to eq([ "Kept", "Sold" ])
      end
    end
  end

  describe "words that depend on how long something is kept" do
    def kept_document = document_from(<<~YAML, key: "privacy")
      privacy:
        title: spec_words.title
        sections:
          deleted: { heading: spec_words.heading, paragraphs: [deleted_after: spec_words.gone] }
          backups: { heading: spec_words.heading, paragraphs: [backups_kept: spec_words.copies_html], needs: backups_kept }
    YAML

    def with_kept_words
      words = {
        heading: "Kept", gone: { days: "Gone after %{deleted_after}.", forever: "Stays.", unreadable: "Not <now>." },
        copies_html: { days: "<b>Copies</b> go after %{backups_kept}.", limited: "Copies go.", unreadable: "Copies stay." }
      }
      with_words(I18n.default_locale, spec_words: words) { yield kept_document }
    end

    def deleted_things_kept(time) = allow(DeletedRetention).to receive(:in_force).and_return(time)

    def backups_go_to(destination) = allow(DatabaseBackup).to receive(:destination).and_return(destination)

    it "read the ones for the state the app is in" do
      with_kept_words do |document|
        html = [ 7, "forever", nil ].map do |time|
          deleted_things_kept(time)
          document.standard_version.sections.first["html"]
        end

        expect(html).to eq([ "<p>Gone after 7 days.</p>", "<p>Stays.</p>", "<p>Not &lt;now&gt;.</p>" ])
      end
    end

    it "read the ones for a time that was chosen, when given one" do
      with_kept_words do |document|
        deleted_things_kept("forever")

        expect(document.sections.first.source(deleted_after: 60)).to eq("<p>Gone after {deleted_after}.</p>")
      end
    end

    it "stay in the page when they can't be read, and go only when the app doesn't have the thing" do
      with_kept_words do |document|
        backups_go_to(DatabaseBackup::Folder.new("/backups", retention: nil, unreadable_retention: "soon"))
        expect(document.standard_version.sections.last["html"]).to eq("<p>Copies stay.</p>")

        backups_go_to(nil)
        expect(kept_document.sections.map(&:key)).to eq(%w[deleted])
      end
    end
  end

  describe "a section about something the app may not have" do
    def reaching_us = document_from(<<~YAML, key: "privacy")
      privacy:
        title: spec_words.title
        sections:
          kept: { heading: spec_words.kept, paragraphs: [spec_words.gone] }
          reach: { heading: spec_words.reach, paragraphs: [spec_words.write], needs: operator_contact }
    YAML

    def with_contact(contact)
      allow(Rails.configuration.x.operator).to receive(:contact).and_return(contact)
      words = { title: "Privacy", kept: "Kept", gone: "Gone.", reach: "Reach us", write: "Write to us." }
      with_words(I18n.default_locale, spec_words: words) { yield reaching_us }
    end

    it "is there while the app has it" do
      with_contact("conduct@example.org") do |document|
        expect(document.sections.map(&:key)).to eq(%w[kept reach])
      end
    end

    it "is left out of the page, the editor and what is published while the app doesn't" do
      with_contact(nil) do |document|
        edit = PolicyEdit.start(document)

        expect(document.standard_version.sections.pluck("key")).to eq(%w[kept])
        expect(edit.sections.map(&:key)).to eq(%w[kept])
        expect(edit.to_version.sections.pluck("key")).to eq(%w[kept])
      end
    end

    it "stays in the history, and is said to be gone from the next version, once the app no longer has it" do
      with_contact("conduct@example.org") { |document| PolicyEdit.start(document).to_version.update!(published_at: Time.current) }

      with_contact(nil) do |document|
        expect(PolicyVersion.current("privacy").shown_sections.pluck("heading")).to eq([ "Kept", "Reach us" ])
        expect(PolicyEdit.start(document).app_changes[:removed]).to eq([ "Reach us" ])
      end
    end

    it "is refused when the app has no such name, naming the policy" do
      document = document_from("privacy: { sections: { reach: { heading: spec_words.reach, needs: backup } } }", key: "privacy")

      expect { document.sections }.to raise_error(ArgumentError, /privacy.*reach.*backup/)
    end
  end

  describe "a line about something the app may not have" do
    def words_about_reaching_us(contact, needs: "operator_contact")
      allow(Rails.configuration.x.operator).to receive(:contact).and_return(contact)
      document = document_from(<<~YAML, key: "privacy")
        privacy:
          sections:
            reach:
              heading: spec_words.reach
              paragraphs: [spec_words.gone, { needs: #{needs}, words: spec_words.write }]
              list: [{ needs: #{needs}, words: { deleted_after: spec_words.kept } }]
      YAML
      words = { reach: "Reach us", gone: "Gone.", write: "Write to us.", kept: { days: "Days.", forever: "Always.", unreadable: "Unknown." } }
      with_words(I18n.default_locale, spec_words: words) { document.sections.sole.source(deleted_after: 7) }
    end

    it "is there only while the app has it, and takes its list along when nothing else is in it" do
      sources = [ "conduct@example.org", nil ].map { words_about_reaching_us(it) }

      expect(sources).to eq([ "<p>Gone.</p><p>Write to us.</p><ul><li>Days.</li></ul>", "<p>Gone.</p>" ])
    end

    it "is refused when the app has no such name, naming the section" do
      expect { words_about_reaching_us(nil, needs: "backup") }.to raise_error(ArgumentError, /reach.*backup/)
    end
  end

  describe "a section with several wordings" do
    def wordings_with(section) = document_from("privacy: { title: spec_words.title, sections: { age: { heading: spec_words.age, #{section} } } }", key: "privacy")

    def three_ages
      wordings_with(<<~YAML)
        pick: true, note: spec_words.note, wordings: {
          13: { label: spec_words.thirteen, paragraphs: [spec_words.from_thirteen] },
          sixteen: { label: spec_words.sixteen, list: [spec_words.from_sixteen, { needs: operator_contact, words: spec_words.ask }] }
        }
      YAML
    end

    def with_ages
      allow(Rails.configuration.x.operator).to receive(:contact).and_return(nil)
      words = {
        title: "Ages", age: "How old", note: "Nobody checks.", thirteen: "13", sixteen: "16", from_thirteen: "Be 13 for %{app_name}.",
        from_sixteen: "Be 16.", ask: "Ask us.", plain: "Plain."
      }
      with_words(I18n.default_locale, spec_words: words) { yield three_ages.sections.sole }
    end

    it "has words and a label of its own for each, in order, and uses the first unless told otherwise" do
      with_ages do |section|
        expect(section.choices).to eq(%w[13 sixteen])
        expect([ *section.choices, "own" ].map { section.label(it) }).to eq([ "13", "16", nil ])
        expect([ nil, "13", "sixteen" ].map { section.source(it) })
          .to eq([ "<p>Be 13 for {app_name}.</p>", "<p>Be 13 for {app_name}.</p>", "<ul><li>Be 16.</li></ul>" ])
        expect(section.choice).to eq("13")
      end
    end

    it "drops a line about something the app doesn't have from one wording only" do
      with_ages do |section|
        allow(Rails.configuration.x.operator).to receive(:contact).and_return("help@example.org")

        expect(section.source("sixteen")).to eq("<ul><li>Be 16.</li><li>Ask us.</li></ul>")
      end
    end

    it "refuses a wording it doesn't have" do
      with_ages do |section|
        expect { section.source("ninety") }.to raise_error(ArgumentError, /age.*ninety/)
      end
    end

    it "starts on the first, or on none when an operator has to pick" do
      wordings = "wordings: { a: { label: spec_words.a, paragraphs: [] }, b: { label: spec_words.b, paragraphs: [] } }"

      starts = [ "", "pick: false, ", "pick: true, " ].map { wordings_with("#{it}#{wordings}").sections.sole.starting_choice }

      expect(starts).to eq([ "a", "a", nil ])
    end

    it "shows the first while nothing is published" do
      with_ages do
        name_in_html = Nokogiri::HTML5.fragment(ERB::Util.html_escape(I18n.t("application.name"))).to_html

        section = three_ages.standard_version.sections.sole

        expect(section).to include("choice" => "13", "html" => "<p>Be 13 for #{name_in_html}.</p>")
      end
    end

    it "is refused when it is incomplete or can't be combined, naming the policy and the section" do
      two = "a: { label: spec_words.a, paragraphs: [] }, b: { label: spec_words.b, paragraphs: [] }"
      wrong = {
        "wordings: { a: { label: spec_words.a, paragraphs: [] } }" => /two/,
        "wordings: [a, b]" => /wordings/,
        "wordings: { #{two}, c: { paragraphs: [] } }" => /c.*label/,
        "wordings: { #{two}, c: { label: spec_words.c } }" => /c.*words/,
        "wordings: { #{two}, c: spec_words.c }" => /c/,
        "wordings: { #{two}, c: { label: spec_words.c, paragraphs: [], colour: red } }" => /c.*colour/,
        "wordings: { #{two}, c: { label: spec_words.c, paragraphs: [], heading: spec_words.c } }" => /c.*heading/,
        "wordings: { #{two}, own: { label: spec_words.c, paragraphs: [] } }" => /own/,
        "wordings: { #{two}, standard: { label: spec_words.c, paragraphs: [] } }" => /standard/,
        "pick: true, paragraphs: [spec_words.plain]" => /pick/,
        "pick: maybe, wordings: { #{two} }" => /pick/,
        "setting: deleted_after, wordings: { #{two} }" => /setting/,
        "table: cookies, wordings: { #{two} }" => /table/,
        "paragraphs: [spec_words.plain], wordings: { #{two} }" => /paragraphs/
      }

      wrong.each do |section, reason|
        expect { wordings_with(section) }.to raise_error(ArgumentError, /privacy, age: .*#{reason.source}/), section
      end
    end
  end

  describe "a section without wordings" do
    it "has the standard one, which it starts on and needs no label for" do
      section = template_section("expected")

      expect(section).to have_attributes(choices: [ "standard" ], starting_choice: "standard", choice: "standard", note: nil)
      expect(section.label("standard")).to be_nil
      expect(section.source("standard")).to eq(section.source)
      expect { section.source("app_only") }.to raise_error(ArgumentError, /app_only/)
    end
  end

  describe "a note for operators" do
    def noted(note)
      document = document_from("privacy: { sections: { age: { heading: spec_words.age, paragraphs: [], note: #{note} } } }", key: "privacy")
      with_words(I18n.default_locale, spec_words: { note: "Nobody checks." }) { document.sections.sole.note }
    end

    it "is there always, or only while the app has or lacks something" do
      allow(Rails.configuration.x.operator).to receive(:contact).and_return(nil)

      notes = [ "spec_words.note", "{ needs: no_operator_contact, words: spec_words.note }", "{ needs: operator_contact, words: spec_words.note }" ].map { noted(it) }

      expect(notes).to eq([ "Nobody checks.", "Nobody checks.", nil ])
    end

    it "is refused when it isn't a key, or a key with what it needs" do
      [ "", "true", "{ words: spec_words.note }", "{ needs: operator_contact }", "{ needs: operator_contact, words: a, when: b }" ].each do |note|
        expect { noted(note) }.to raise_error(ArgumentError, /privacy, age: note/), note
      end
    end
  end

  describe "what a policy says about itself" do
    it "is refused when the app doesn't know it, naming the policy" do
      wrong = [ "hidden_until_publish: true", "hidden_until_published: soon", "hidden_until_published: ", "agreement: 'yes'", "agreement: " ]

      wrong.each do |said|
        expect { document_from("privacy: { #{said}, sections: {} }", key: "privacy") }.to raise_error(ArgumentError, /privacy, #{said[/\w+/]}/), said
      end
    end

    it "can be true or false" do
      said = [ true, false ].map do |value|
        document = document_from("privacy: { agreement: #{value}, hidden_until_published: #{value}, sections: {} }", key: "privacy")
        [ document.asks_for_agreement?, document.hidden_until_published? ]
      end

      expect(said).to eq([ [ true, true ], [ false, false ] ])
    end

    it "is never read from an app's own file, so a key there can't stop the app" do
      document = document_with_own(<<~YAML)
        code_of_conduct:
          owner: the board
          agreement: maybe
          hidden_until_published: true
          sections: { kitchen: { heading: code_of_conduct.expected.heading } }
      YAML

      expect(document.sections.map(&:key)).to eq(%w[kitchen])
      expect(document).to have_attributes(asks_for_agreement?: true, hidden_until_published?: false)
    end
  end

  describe "#visible?" do
    it "needs the policy to be available, and published when it is hidden until then" do
      switch_code_of_conduct(false)
      hidden = document_from("privacy: { hidden_until_published: true, sections: {} }", key: "privacy")
      ordinary = document_from("privacy: { sections: {} }", key: "privacy")
      published = create(:policy_version)

      seen = [ template_document, ordinary, hidden ].map { |document| [ nil, document.standard_version, published ].map { document.visible?(it) } }

      expect([ ordinary, hidden ].map(&:hidden_until_published?)).to eq([ false, true ])
      expect(seen).to eq([ [ false, false, false ], [ true, true, true ], [ false, false, true ] ])
    end
  end

  describe "#available?" do
    it "follows the setting for the code of conduct" do
      switch_code_of_conduct(false)
      expect(template_document.available?).to be(false)

      switch_code_of_conduct(true)
      expect(template_document.available?).to be(true)
    end

    it "is true for any other policy" do
      switch_code_of_conduct(false)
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

  describe "#standard_version" do
    def two_sections(key: "code_of_conduct")
      document_from(<<~YAML, key: key)
        #{key}:
          sections:
            welcome: { heading: spec_words.welcome, paragraphs: [spec_words.greeting_html] }
            help: { heading: spec_words.help, paragraphs: [spec_words.stay, spec_words.reach] }
      YAML
    end

    def with_standard_words(contact: "conduct@example.org")
      allow(Rails.configuration.x.operator).to receive(:contact).and_return(contact)
      words = {
        application: { name: "Example Club" },
        code_of_conduct: { revised_on: "2026-03-01" },
        spec_words: {
          welcome: "Welcome", greeting_html: "<script>x()</script>Hello from %{app_name}",
          help: "Help", stay: "Stay kind.", reach: "Write to %{contact}."
        }
      }
      with_words(I18n.default_locale, words) { yield }
    end

    it "is version 0 of the policy, dated when the standard wording was revised" do
      with_standard_words do
        version = two_sections.standard_version

        revised = Time.zone.local(2026, 3, 1)
        expect(version).to be_a(PolicyVersion).and have_attributes(
          policy: "code_of_conduct", number: 0, published_at: revised, agreement_since: revised,
          publisher: nil, publisher_name: nil, note: nil
        )
      end
    end

    it "has no dates for a policy whose standard wording has none" do
      with_standard_words do
        version = two_sections(key: "privacy").standard_version

        expect(version).to have_attributes(policy: "privacy", published_at: nil, agreement_since: nil)
      end
    end

    it "holds each section of the document, in order, as written and as read" do
      with_standard_words do
        version = two_sections.standard_version

        expect(version.sections).to eq([
          { "key" => "welcome", "heading" => "Welcome", "choice" => "standard", "included" => true,
            "source" => "<p><script>x()</script>Hello from {app_name}</p>", "html" => "<p>Hello from Example Club</p>" },
          { "key" => "help", "heading" => "Help", "choice" => "standard", "included" => true,
            "source" => "<p>Stay kind.</p><p>Write to {operator_contact}.</p>",
            "html" => '<p>Stay kind.</p><p>Write to <a href="mailto:conduct@example.org">conduct@example.org</a>.</p>' }
        ])
      end
    end

    it "keeps every fact its sections used" do
      with_standard_words do
        version = two_sections.standard_version

        expect(version.facts).to eq("app_name" => "Example Club", "operator_contact" => "conduct@example.org")
      end
    end

    it "leaves out the sentence about a contact nobody gave, and records that there was none" do
      with_standard_words(contact: nil) do
        version = two_sections.standard_version

        expect(version.sections.last["html"]).to eq("<p>Stay kind.</p>")
        expect(version.facts).to eq("app_name" => "Example Club", "operator_contact" => nil)
      end
    end

    it "saves nothing" do
      with_standard_words do
        document = two_sections

        expect { expect(document.standard_version).to be_new_record }.not_to change(PolicyVersion, :count)
      end
    end
  end
end
