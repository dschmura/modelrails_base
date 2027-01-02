require "rails_helper"

RSpec.describe PolicyEdit do
  include RetentionPromises

  def club_document
    PolicyDocument.new("code_of_conduct", "title" => "code_of_conducts.show.title", "agreement" => true, "sections" => {
      "welcome" => { "heading" => "spec_words.welcome", "paragraphs" => [ "spec_words.greeting" ] },
      "help" => { "heading" => "spec_words.help", "paragraphs" => [ "spec_words.reach" ] }
    })
  end

  def in_the_club
    allow(Rails.configuration.x.operator).to receive(:contact).and_return("conduct@example.org")
    I18n.backend.store_translations(I18n.default_locale,
      application: { name: "Example Club" },
      spec_words: { welcome: "Welcome", greeting: "Hello from %{app_name}.", help: "Help", reach: "Write to %{contact}." })
    yield
  ensure
    I18n.backend.reload!
  end

  def entry(key, source:, choice: "own", included: true)
    { "key" => key, "heading" => "Heading that day", "choice" => choice, "included" => included,
      "source" => source, "html" => source }
  end

  def section_in(edit, key) = edit.sections.find { |section| section.key == key }

  def submit(edit, key, **values) = edit.sections_attributes = { key => values.stringify_keys }

  def mistakes_in(edit, context = nil)
    edit.validate(context)
    edit.errors.map { |error| [ error.attribute, error.message, error.options[:field] ] }
  end

  def message(key, **values) = I18n.t("policy_documents.policy_edit.#{key}", **values)

  def too_deep = "#{"<b>" * 1000}Deep"

  describe ".start" do
    it "starts from the standard wording while nothing is published" do
      in_the_club do
        edit = described_class.start(club_document)

        expect(edit).to have_attributes(based_on: 0, note: nil, agreement: nil)
        expect(edit.sections.map { |section| [ section.key, section.heading, section.choice, section.own_text, section.included ] })
          .to eq([
            [ "welcome", "Welcome", "standard", "<p>Hello from {app_name}.</p>", true ],
            [ "help", "Help", "standard", "<p>Write to {operator_contact}.</p>", true ]
          ])
      end
    end

    it "keeps a section switched off when the version it starts from doesn't have it" do
      in_the_club do
        emptied = create(:policy_version, number: 1, sections: [])
        older = create(:policy_version, number: 2, sections: [ entry("welcome", source: "<p>First.</p>", included: false) ])
        create(:policy_version, number: 3, sections: [ entry("welcome", source: "<p>Third.</p>"), entry("help", source: "<p>Ask.</p>", included: false) ])

        starts = [ emptied, older ].map { |from| described_class.start(club_document, from: from).sections }

        expect(starts.map { |sections| sections.map(&:included) }).to eq([ [ true, false ], [ false, false ] ])
        expect(starts.flatten.map(&:choice)).to eq(%w[standard standard own standard])
      end
    end

    it "starts from the current version, with the headings and order of today" do
      in_the_club do
        create(:policy_version, number: 1, sections: [ entry("welcome", source: "<p>First.</p>") ])
        create(:policy_version, number: 2, sections: [
          entry("help", source: "<p>Ask Ana.</p>", included: false), entry("welcome", source: "<p>Second.</p>")
        ])

        edit = described_class.start(club_document)

        expect(edit.based_on).to eq(2)
        expect(edit.sections.map { |section| [ section.heading, section.choice, section.own_text, section.included ] })
          .to eq([ [ "Welcome", "own", "<p>Second.</p>", true ], [ "Help", "own", "<p>Ask Ana.</p>", false ] ])
      end
    end

    it "switches a section on only when both the older version and the current one have it on" do
      in_the_club do
        kept = [ [ true, true ], [ true, false ], [ false, true ], [ false, false ] ].map do |was, is|
          PolicyVersion.delete_all
          older, _current = [ was, is ].each_with_index.map do |included, index|
            create(:policy_version, number: index + 1, sections: [ entry("welcome", source: "<p>Hi.</p>", included: included) ])
          end
          described_class.start(club_document, from: older).sections.first.shown?
        end

        expect(kept).to eq([ true, false, false, false ])
      end
    end

    it "takes an older version's choices but stays based on the current one" do
      in_the_club do
        older = create(:policy_version, number: 1, sections: [ entry("welcome", source: "<p>First.</p>") ])
        create(:policy_version, number: 2, sections: [ entry("welcome", source: "<p>Second.</p>") ])

        edit = described_class.start(club_document, from: older)

        expect(edit.based_on).to eq(2)
        expect(section_in(edit, "welcome").own_text).to eq("<p>First.</p>")
      end
    end

    it "offers today's standard wording where the version used the standard wording of its day" do
      in_the_club do
        create(:policy_version, sections: [ entry("welcome", source: "<p>Old standard.</p>", choice: "standard", included: false) ])

        section = section_in(described_class.start(club_document), "welcome")

        expect(section).to have_attributes(choice: "standard", own_text: "<p>Hello from {app_name}.</p>", included: false)
      end
    end

    it "leaves out a section the code no longer has, and adds one that is new to it" do
      in_the_club do
        create(:policy_version, sections: [ entry("retired", source: "<p>Gone.</p>"), entry("welcome", source: "<p>Hi.</p>") ])

        edit = described_class.start(club_document)

        expect(edit.sections.map(&:key)).to eq(%w[welcome help])
        expect(section_in(edit, "help"))
          .to have_attributes(choice: "standard", own_text: "<p>Write to {operator_contact}.</p>", included: true)
      end
    end
  end

  describe "the digest of a section's standard wording" do
    def digest_of(key) = section_in(described_class.start(club_document), key).digest

    it "changes with what people would read, and only then" do
      in_the_club do
        first = digest_of("welcome")
        expect(digest_of("welcome")).to eq(first)

        I18n.backend.store_translations(I18n.default_locale, spec_words: { greeting: "Good to see you, %{app_name}." })
        reworded = digest_of("welcome")
        I18n.backend.store_translations(I18n.default_locale, application: { name: "Another Club" })
        renamed = digest_of("welcome")
        I18n.backend.store_translations(I18n.default_locale, spec_words: { welcome: "Hello" })

        expect([ first, reworded, renamed, digest_of("welcome") ].uniq.size).to eq(4)
      end
    end
  end

  describe "#app_changes" do
    def published(*keys)
      standard = club_document.standard_version.sections.select { |section| section["key"].in?(keys) }
      create(:policy_version, number: 1, sections: standard + [ entry("photos", source: "<p>Ask first.</p>") ])
    end

    it "names what would change if nothing was typed, and nothing the operator typed" do
      in_the_club do
        published("welcome")
        I18n.backend.store_translations(I18n.default_locale, spec_words: { greeting: "Good to see you." })
        edit = described_class.start(club_document)
        submit(edit, "help", choice: "own", own_text: "<p>Ask Ana.</p>", included: "0")

        expect(edit.app_changes).to eq(reworded: [ "Welcome" ], added: [ "Help" ], removed: [ "Heading that day" ])
      end
    end

    it "names a section of our own when something filled into it has changed" do
      in_the_club do
        create(:policy_version, sections: [
          entry("welcome", source: "<p>Hi from {app_name}.</p>").merge("heading" => "Welcome", "html" => "<p>Hi from Old Club.</p>"),
          entry("help", source: "<p>Ask Ana.</p>").merge("heading" => "Help")
        ])

        expect(described_class.start(club_document).app_changes).to eq(reworded: [ "Welcome" ], added: [], removed: [])
      end
    end

    it "leaves out a section where only a value it was told of has changed, and keeps one that changed in another way too" do
      in_the_club do
        published = club_document.standard_version
        create(:policy_version, sections: published.sections, facts: published.facts)
        I18n.backend.store_translations(I18n.default_locale, application: { name: "New Club" })
        allow(Rails.configuration.x.operator).to receive(:contact).and_return("help@example.org")

        told = [ [], %w[app_name], %w[app_name operator_contact] ].map { |names| described_class.start(club_document).app_changes(apart_from: names)[:reworded] }
        I18n.backend.store_translations(I18n.default_locale, spec_words: { greeting: "Welcome to %{app_name}." })
        reworded = described_class.start(club_document).app_changes(apart_from: %w[app_name operator_contact])[:reworded]

        expect(told).to eq([ %w[Welcome Help], %w[Help], [] ])
        expect(reworded).to eq(%w[Welcome])
      end
    end

    it "has nothing when nothing is published, or the current version reads the same" do
      in_the_club do
        before = described_class.start(club_document).app_changes
        create(:policy_version, sections: club_document.standard_version.sections)

        expect([ before, described_class.start(club_document).app_changes ].map { |changes| changes.values.flatten }).to eq([ [], [] ])
      end
    end

    it "has nothing when the edit starts from an earlier version, but does from the current one" do
      in_the_club do
        earlier = published("welcome")
        current = create(:policy_version, number: 2, sections: [ entry("photos", source: "<p>Ask first.</p>") ])

        expect(described_class.start(club_document, from: earlier).app_changes).to be_empty
        expect(described_class.start(club_document, from: current).app_changes[:removed]).to eq([ "Heading that day" ])
      end
    end
  end

  describe "#sections_attributes=" do
    it "takes what the form sends and ignores sections it doesn't know" do
      in_the_club do
        edit = described_class.start(club_document)

        edit.assign_attributes(
          "based_on" => "3", "note" => "Shorter", "agreement" => "nobody",
          "sections_attributes" => {
            "help" => { "choice" => "own", "own_text" => "<p>Ask Ana.</p>", "included" => "0" },
            "nowhere" => { "choice" => "own", "own_text" => "<p>Lost.</p>", "included" => "1" }
          }
        )

        expect(edit).to have_attributes(based_on: 3, note: "Shorter", agreement: "nobody")
        expect(edit.sections.map(&:key)).to eq(%w[welcome help])
        expect(section_in(edit, "help")).to have_attributes(choice: "own", own_text: "<p>Ask Ana.</p>", included: false)
        expect(section_in(edit, "welcome")).to have_attributes(choice: "standard", included: true)
      end
    end

    it "takes permitted request parameters" do
      in_the_club do
        edit = described_class.start(club_document)
        sent = ActionController::Parameters.new(sections_attributes: { help: { choice: "own", own_text: "<p>Ask Ana.</p>" } })

        edit.assign_attributes(sent.permit(sections_attributes: { help: %i[choice own_text included] }))

        expect(section_in(edit, "help")).to have_attributes(choice: "own", own_text: "<p>Ask Ana.</p>", included: true)
      end
    end

    it "refuses a choice no form can send" do
      in_the_club do
        edit = described_class.start(club_document)

        expect { submit(edit, "help", choice: "other") }.to raise_error(ArgumentError, /other/)
        expect { section_in(edit, "help").choice = nil }.to raise_error(ArgumentError)
        expect(section_in(edit, "help").choice).to eq("standard")
      end
    end
  end

  describe "what is always checked" do
    it "accepts the standard wording as it is" do
      in_the_club do
        edit = described_class.start(club_document)

        expect(mistakes_in(edit)).to be_empty
      end
    end

    it "wants at least one section" do
      in_the_club do
        edit = described_class.start(club_document)
        edit.sections.each { |section| section.included = "0" }

        expect(mistakes_in(edit)).to eq([ [ :base, message("no_sections"), nil ] ])
      end
    end

    it "names a section of our own with nothing written" do
      in_the_club do
        edit = described_class.start(club_document)
        submit(edit, "help", choice: "own", own_text: "<p> <br></p>")

        expect(mistakes_in(edit)).to eq([ [ :base, message("empty", heading: "Help"), "help_own_text" ] ])
      end
    end

    it "names each thing in braces the app doesn't know, once for each section" do
      in_the_club do
        edit = described_class.start(club_document)
        submit(edit, "welcome", choice: "own", own_text: "<p>{app_name} {city} {city} {street}</p>")
        submit(edit, "help", choice: "own", own_text: "<p>{city}</p>")

        expect(mistakes_in(edit)).to eq([
          [ :base, message("unknown_word", heading: "Welcome", marker: "{city}"), "welcome_own_text" ],
          [ :base, message("unknown_word", heading: "Welcome", marker: "{street}"), "welcome_own_text" ],
          [ :base, message("unknown_word", heading: "Help", marker: "{city}"), "help_own_text" ]
        ])
      end
    end

    it "lets a switched-off section be empty or hold unknown braces" do
      in_the_club do
        edit = described_class.start(club_document)
        submit(edit, "help", choice: "own", own_text: "", included: "0")
        expect(mistakes_in(edit)).to be_empty

        submit(edit, "help", own_text: "<p>{city}</p>")
        expect(mistakes_in(edit)).to be_empty
      end
    end

    it "ignores text written for a section that uses the standard wording" do
      in_the_club do
        edit = described_class.start(club_document)
        submit(edit, "welcome", choice: "standard", own_text: "<p>{city}</p>")
        submit(edit, "help", choice: "standard", own_text: too_deep)

        expect(mistakes_in(edit)).to be_empty
      end
    end

    it "asks for plain text when the HTML is nested too deep or a tag has too many attributes" do
      in_the_club do
        edit = described_class.start(club_document)
        submit(edit, "welcome", choice: "own", own_text: too_deep)
        submit(edit, "help", choice: "own", own_text: "<p #{Array.new(500) { |i| "a#{i}" }.join(" ")}>Hi</p>")

        expect(mistakes_in(edit)).to eq([
          [ :base, message("unreadable", heading: "Welcome"), "welcome_own_text" ],
          [ :base, message("unreadable", heading: "Help"), "help_own_text" ]
        ])
      end
    end

    it "asks for plain text when the parser could still read the HTML but cleaning it would be slow" do
      in_the_club do
        edit = described_class.start(club_document)
        submit(edit, "help", choice: "own", own_text: "#{"<i>" * 31}Deep")

        expect(mistakes_in(edit)).to eq([ [ :base, message("unreadable", heading: "Help"), "help_own_text" ] ])
      end
    end

    it "asks for plain text in a switched-off section too, because its text is kept" do
      in_the_club do
        edit = described_class.start(club_document)
        submit(edit, "help", choice: "own", own_text: too_deep, included: "0")

        expect(mistakes_in(edit)).to eq([ [ :base, message("unreadable", heading: "Help"), "help_own_text" ] ])
      end
    end

    it "takes a section's own text up to the limit, and names one that goes over it" do
      in_the_club do
        edit = described_class.start(club_document)
        submit(edit, "welcome", choice: "own", own_text: "a" * 50_000)
        submit(edit, "help", choice: "own", own_text: "a" * 50_001)

        expect(mistakes_in(edit)).to eq([ [ :base, message("too_long", heading: "Help"), "help_own_text" ] ])
      end
    end

    it "says only that a text is too long, without reading it, even in a switched-off section" do
      in_the_club do
        edit = described_class.start(club_document)
        submit(edit, "welcome", choice: "own", own_text: "{city}#{too_deep}#{"a" * 50_000}")
        submit(edit, "help", choice: "own", own_text: "a" * 50_001, included: "0")
        allow(PolicyText).to receive(:new).and_call_original

        mistakes = mistakes_in(edit)

        expect(mistakes).to eq([
          [ :base, message("too_long", heading: "Welcome"), "welcome_own_text" ],
          [ :base, message("too_long", heading: "Help"), "help_own_text" ]
        ])
        expect(PolicyText).not_to have_received(:new)
      end
    end

    it "doesn't measure text left in a section that uses the standard wording" do
      in_the_club do
        edit = described_class.start(club_document)
        submit(edit, "help", choice: "standard", own_text: "a" * 50_001)

        expect(mistakes_in(edit)).to be_empty
      end
    end
  end

  describe "a section with a table" do
    def cookies_edit = described_class.start(PolicyDocument.find("cookies"))

    def publish_cookies(number, sections = PolicyDocument.find("cookies").standard_version.sections)
      create(:policy_version, policy: "cookies", number: number, sections: sections)
    end

    it "stays shown, whatever a form sends or an earlier version says" do
      add_cookies_policy
      sent = cookies_edit
      submit(sent, "list", choice: "standard", included: "0")
      publish_cookies(1, [ entry("list", source: "<p>Hidden.</p>", included: false) ])

      versions = [ sent, cookies_edit ].map(&:to_version)

      expect(versions.map { it.shown_sections.last }).to all(include("key" => "list", "rows" => CookieList.rows))
    end

    it "can have no words of our own, which any other section needs" do
      add_cookies_policy
      edit = cookies_edit
      %w[about list].each { |key| submit(edit, key, choice: "own", own_text: "<p> <br></p>") }

      expect(mistakes_in(edit)).to eq([ [ :base, message("empty", heading: I18n.t("cookies_policy_words.about")), "about_own_text" ] ])
    end

    it "is still refused words the app doesn't know" do
      add_cookies_policy
      edit = cookies_edit
      submit(edit, "list", choice: "own", own_text: "<p>{city}</p>")

      unknown = message("unknown_word", heading: I18n.t("cookies_policy_words.list"), marker: "{city}")
      expect(mistakes_in(edit)).to eq([ [ :base, unknown, "list_own_text" ] ])
    end

    it "is named when the version people read was published without the table" do
      add_cookies_policy
      publish_cookies(1, PolicyDocument.find("cookies").standard_version.sections.map { it.except("rows") })

      expect(cookies_edit.app_changes).to eq(reworded: [ I18n.t("cookies_policy_words.list") ], added: [], removed: [])
    end

    it "needn't be read again when only the cookies changed" do
      add_cookies_policy
      publish_cookies(1)
      list_optional_cookie

      expect(CookieList.rows).not_to eq(PolicyVersion.current("cookies").sections.last["rows"])
      expect(cookies_edit.app_changes.values.flatten).to be_empty
    end
  end

  describe "a section with several wordings" do
    def wordings_edit(**from) = described_class.start(PolicyDocument.find("cookies"), **from)

    def publish_wordings(*sections, number: 1) = create(:policy_version, policy: "cookies", number: number, sections: sections)

    # What the form sends. An operator who picks nothing sends no choice at all.
    def send_wordings(edit, **fields)
      sent = { use: { choice: "app_only" }, age: {}, leaving: { choice: "standard" } }.merge(fields)
      edit.sections_attributes = sent.to_h { |key, values| [ key.to_s, { digest: section_in(edit, key.to_s).digest, **values } ] }
      edit
    end

    def no_choice = [ :base, message("no_choice", heading: wordings_words("age")), "age_section" ]

    it "starts on the first wording, or on none when one has to be picked" do
      add_policy_with_wordings

      sections = wordings_edit.sections

      expect(sections.map(&:choice)).to eq([ "app_only", nil, "standard" ])
      expect(sections.map(&:choices)).to eq([ %w[app_only ask own], %w[thirteen sixteen own], %w[standard own] ])
      expect(sections.map(&:own_text)).to eq([
        "<p>We store what you post.</p><ul><li>Nothing else.</li></ul>", "<p>Be at least 13 to use {app_name}.</p>", "<p>What you posted stays.</p>"
      ])
      expect(section_in(wordings_edit, "use").standard_source("ask")).to eq("<p>{app_name} asks you first.</p>")
    end

    it "stores the wording that was picked with its words, and picks it again the next time" do
      add_policy_with_wordings
      publisher = create(:user)

      version = send_wordings(wordings_edit, use: { choice: "ask" }, age: { choice: "sixteen" }).publish(by: publisher)
      again = wordings_edit.sections

      name_in_html = Nokogiri::HTML5.fragment(ERB::Util.html_escape(I18n.t("application.name"))).to_html
      expect(version.sections.map { it.values_at("choice", "html") }).to eq([
        [ "ask", "<p>#{name_in_html} asks you first.</p>" ], [ "sixteen", "<p>Be at least 16 to use #{name_in_html}.</p>" ], [ "standard", "<p>What you posted stays.</p>" ]
      ])
      expect(again.map(&:choice)).to eq(%w[ask sixteen standard])
      expect(again.first.own_text).to eq("<p>{app_name} asks you first.</p>")
    end

    it "picks an earlier version's wording, and today's words for it" do
      add_policy_with_wordings
      earlier = publish_wordings(entry("use", source: "<p>Old words.</p>", choice: "ask"))
      publish_wordings(entry("use", source: "<p>Other words.</p>", choice: "app_only"), number: 2)

      section = section_in(wordings_edit(from: earlier), "use")

      expect(section).to have_attributes(choice: "ask", source: "<p>{app_name} asks you first.</p>")
    end

    it "opens a wording the app no longer has as our own words, and changes nothing people read" do
      add_policy_with_wordings
      stored = [ [ "use", "retired" ], [ "age", "standard" ], [ "leaving", "ask" ] ]
      publish_wordings(*stored.map { |key, choice| entry(key, source: "<p>Kept.</p>", choice: choice).merge("heading" => wordings_words(key)) })

      edit = wordings_edit

      expect(edit.sections.map { [ it.choice, it.source ] }).to eq([ [ "own", "<p>Kept.</p>" ] ] * 3)
      expect(edit.app_changes.values.flatten).to be_empty
    end

    it "has to be picked before it is previewed or published, and only that is said" do
      add_policy_with_wordings
      edit = send_wordings(wordings_edit)

      expect([ nil, :publish ].map { mistakes_in(edit, it) }).to eq([ [ no_choice ], [ no_choice ] ])
    end

    it "isn't picked by what someone else published meanwhile" do
      add_policy_with_wordings
      publish_wordings(entry("age", source: "<p>18</p>", choice: "sixteen"))

      edit = send_wordings(wordings_edit)

      expect(section_in(edit, "age").choice).to be_nil
      expect(mistakes_in(edit)).to eq([ no_choice ])
    end

    it "is still said to be new when the form never showed it" do
      add_policy_with_wordings
      edit = send_wordings(wordings_edit)
      edit.sections_attributes = { "use" => { "choice" => "ask", "digest" => section_in(edit, "use").digest } }

      fields = mistakes_in(edit, :publish).filter_map { |_, text, field| field if text == message("not_seen", heading: wordings_words(field.delete_suffix("_section"))) }

      expect(fields).to eq(%w[age_section leaving_section])
    end

    it "has to be picked again when the form sent none, even where the first is picked to start with" do
      add_policy_with_wordings

      edit = send_wordings(wordings_edit, use: {}, age: { choice: "sixteen" })

      expect(section_in(edit, "use").choice).to be_nil
      expect(mistakes_in(edit, :publish)).to eq([ [ :base, message("no_choice", heading: wordings_words("use")), "use_section" ] ])
    end

    it "is the only kind that can be left without a choice: one wording sent without it still counts as new" do
      add_policy_with_wordings

      edit = send_wordings(wordings_edit, age: { choice: "sixteen" }, leaving: {})

      expect(section_in(edit, "leaving").choice).to eq("standard")
      expect(mistakes_in(edit, :publish)).to eq([ [ :base, message("not_seen", heading: wordings_words("leaving")), "leaving_section" ] ])
    end

    it "needs no pick while it is switched off, and opens without one again" do
      add_policy_with_wordings

      version = send_wordings(wordings_edit, age: { included: "0" }).publish(by: create(:user))

      expect(version.sections.second).to include("included" => false)
      expect(version.sections.second).not_to have_key("choice")
      expect(section_in(wordings_edit, "age")).to have_attributes(choice: nil, included: false)
    end

    it "can have our own words instead" do
      add_policy_with_wordings

      edit = send_wordings(wordings_edit, age: { choice: "own", own_text: "<p>Any age.</p>" })

      expect(mistakes_in(edit, :publish)).to be_empty
      expect(edit.to_version.sections.second).to include("choice" => "own", "html" => "<p>Any age.</p>")
    end

    it "refuses a choice that is another section's, and none where there is only one wording" do
      add_policy_with_wordings
      use, age, leaving = wordings_edit.sections

      [ [ use, "sixteen" ], [ use, "standard" ], [ age, "" ], [ leaving, "ask" ], [ leaving, nil ] ].each do |section, choice|
        expect { section.choice = choice }.to raise_error(ArgumentError), "#{section.key} took #{choice.inspect}"
      end
    end

    it "has another digest when any of its wordings changes" do
      add_policy_with_wordings
      digests = -> { wordings_edit.sections.map(&:digest) }
      before = digests.call

      reword_wording(:ask_text, "We ask.")

      expect(digests.call.zip(before).map { |now, was| now == was }).to eq([ false, true, true ])
    end

    it "offers how long something is kept when only a later wording mentions it" do
      add_policy_with_wordings
      offered = -> { wordings_edit.offered_facts.keys }
      before = offered.call

      reword_wording(:ask_text, "Kept for %{changes_kept}.")

      expect(offered.call - before).to eq(%w[changes_kept])
    end
  end

  describe "standard wording that changed while the form was open" do
    def edit_reworded_meanwhile
      digest = section_in(described_class.start(club_document), "welcome").digest
      I18n.backend.store_translations(I18n.default_locale, spec_words: { greeting: "Good to see you." })
      edit = described_class.start(club_document)
      edit.agreement = "nobody"
      [ edit, digest ]
    end

    def sending(edit, **fields)
      edit.sections_attributes = {
        "welcome" => fields, "help" => { choice: "standard", digest: section_in(edit, "help").digest }
      }
      edit
    end

    it "is refused when publishing, and never for a preview" do
      in_the_club do
        edit, digest = edit_reworded_meanwhile
        sending(edit, choice: "standard", digest: digest)

        expect(mistakes_in(edit, :publish)).to eq([ [ :base, message("reworded", heading: "Welcome"), "welcome_section" ] ])
        expect(mistakes_in(edit)).to be_empty
      end
    end

    it "doesn't matter for a section with our own words, or one that is switched off" do
      in_the_club do
        edit, digest = edit_reworded_meanwhile

        expect(mistakes_in(sending(edit, choice: "own", own_text: "<p>Hi</p>", digest: digest), :publish)).to be_empty
        expect(mistakes_in(sending(edit, choice: "standard", included: "0", digest: digest), :publish)).to be_empty
      end
    end
  end

  describe "what is checked before publishing" do
    it "wants a note from version 2 on, and never for a preview" do
      in_the_club do
        create(:policy_version, number: 1)
        edit = described_class.start(club_document)
        edit.assign_attributes(agreement: "nobody", note: " ")

        expect(mistakes_in(edit, :publish)).to eq([ [ :base, message("no_note"), "note" ] ])
        expect(mistakes_in(edit)).to be_empty
      end
    end

    it "wants no note for the first version" do
      in_the_club do
        edit = described_class.start(club_document)
        edit.agreement = "everyone"

        expect(mistakes_in(edit, :publish)).to be_empty
      end
    end

    it "wants a choice about agreeing, and never for a preview" do
      in_the_club do
        edit = described_class.start(club_document)

        expect(mistakes_in(edit, :publish)).to eq([ [ :base, message("no_agreement"), "agreement" ] ])
        expect(mistakes_in(edit)).to be_empty
      end
    end

    it "counts an agreement it doesn't know as no choice" do
      in_the_club do
        edit = described_class.start(club_document)
        edit.agreement = "somebody"

        expect(mistakes_in(edit, :publish)).to eq([ [ :base, message("no_agreement"), "agreement" ] ])
      end
    end

    it "says who published since and when, and never for a preview" do
      in_the_club do
        edit = described_class.start(club_document)
        edit.agreement = "everyone"
        publisher = create(:user, first_name: "Ana", last_name: "Ruiz")
        create(:policy_version, number: 1, publisher: publisher, published_at: Time.zone.local(2026, 3, 1, 9))

        date = I18n.l(Date.new(2026, 3, 1), format: :long)
        expect(mistakes_in(edit, :publish))
          .to eq([ [ :base, message("published_since", name: "Ana Ruiz", number: 1, date: date), nil ] ])
        expect(mistakes_in(edit)).to be_empty
      end
    end

    it "hands over the version published since, and no other mistake does" do
      in_the_club do
        edit = described_class.start(club_document)
        newer = create(:policy_version, number: 1)

        edit.validate(:publish)

        expect(edit.errors.map { |error| [ error.message == message("no_agreement"), error.options[:newer] ] })
          .to contain_exactly([ true, nil ], [ false, newer ])
      end
    end

    it "says someone published when the name is missing" do
      in_the_club do
        edit = described_class.start(club_document)
        edit.agreement = "everyone"
        create(:policy_version, number: 1, publisher: nil, published_at: Time.zone.local(2026, 3, 1, 9))

        date = I18n.l(Date.new(2026, 3, 1), format: :long)
        expect(mistakes_in(edit, :publish).map(&:second))
          .to eq([ message("published_since", name: message("someone"), number: 1, date: date) ])
      end
    end
  end

  describe "a section the form didn't show" do
    it "is refused when publishing, and never for a preview" do
      in_the_club do
        edit = described_class.start(club_document)
        edit.agreement = "everyone"
        submit(edit, "welcome", choice: "standard", digest: section_in(edit, "welcome").digest)

        expect(mistakes_in(edit, :publish)).to eq([ [ :base, message("not_seen", heading: "Help"), "help_section" ] ])
        expect(mistakes_in(edit)).to be_empty
      end
    end

    it "counts as not shown when its choice is missing, or when no section was sent" do
      in_the_club do
        edit = described_class.start(club_document)
        edit.agreement = "everyone"

        edit.sections_attributes = { "welcome" => { "choice" => "own", "own_text" => "<p>Hi</p>" }, "help" => { "included" => "1" } }
        expect(mistakes_in(edit, :publish).map(&:last)).to eq([ "help_section" ])

        edit.sections_attributes = {}
        expect(mistakes_in(edit, :publish).map(&:last)).to eq([ "welcome_section", "help_section" ])
      end
    end

    it "is accepted once the form has sent it" do
      in_the_club do
        edit = described_class.start(club_document)
        edit.agreement = "everyone"

        edit.sections_attributes = edit.sections.to_h { |section| [ section.key, { choice: "standard", digest: section.digest } ] }

        expect(mistakes_in(edit, :publish)).to be_empty
      end
    end
  end

  describe "#first?" do
    it "goes by the version the edit is based on" do
      in_the_club do
        edit = described_class.start(club_document)

        answers = [ nil, 0, 1 ].map { |number| edit.tap { edit.based_on = number }.first? }

        expect(answers).to eq([ true, true, false ])
      end
    end
  end

  describe "#newer_version" do
    it "is nothing while the edit's version is the current one" do
      in_the_club do
        create(:policy_version, number: 1)

        edit = described_class.start(club_document)

        expect(edit.newer_version).to be_nil
        expect(edit).not_to be_stale
      end
    end

    it "knows when someone else has published since it began" do
      in_the_club do
        edit = described_class.start(club_document)

        create(:policy_version, number: 1)

        expect(edit).to be_stale
        expect(edit.newer_version.number).to eq(1)
      end
    end

    it "asks the database every time, past the copy a request keeps" do
      in_the_club do
        edit = described_class.start(club_document)

        reads = PolicyVersion.cache { count_selects_touching("policy_versions") { 2.times { edit.newer_version } } }

        expect(reads).to eq(2)
      end
    end
  end

  describe "#to_version" do
    it "is the next version, complete and unsaved" do
      in_the_club do
        create(:policy_version, number: 4)
        edit = described_class.start(club_document)
        edit.note = "Shorter"
        submit(edit, "welcome", choice: "own", own_text: "<script>x()</script><p>Hi, {app_name}!</p>")

        version = edit.to_version

        expect(version).to be_new_record.and have_attributes(
          policy: "code_of_conduct", number: 5, note: "Shorter",
          published_at: nil, agreement_since: nil, publisher: nil, publisher_name: nil
        )
        expect(version.sections).to eq([
          { "key" => "welcome", "heading" => "Welcome", "choice" => "own", "included" => true,
            "source" => "<script>x()</script><p>Hi, {app_name}!</p>", "html" => "<p>Hi, Example Club!</p>" },
          { "key" => "help", "heading" => "Help", "choice" => "standard", "included" => true,
            "source" => "<p>Write to {operator_contact}.</p>",
            "html" => '<p>Write to <a href="mailto:conduct@example.org">conduct@example.org</a>.</p>' }
        ])
        expect(version.facts).to eq("app_name" => "Example Club", "operator_contact" => "conduct@example.org")
      end
    end

    it "keeps a switched-off section's text but not the facts only it uses" do
      in_the_club do
        edit = described_class.start(club_document)
        submit(edit, "help", choice: "own", own_text: "<p>Ask {operator_contact}</p>", included: "0")

        version = edit.to_version

        expect(version.sections.last).to include("choice" => "own", "included" => false, "source" => "<p>Ask {operator_contact}</p>")
        expect(version.facts).to eq("app_name" => "Example Club")
      end
    end

    it "uses today's standard wording, whatever is left in the editor or was published before" do
      in_the_club do
        create(:policy_version, sections: [ entry("welcome", source: "<p>Old standard.</p>", choice: "standard") ])
        edit = described_class.start(club_document)
        submit(edit, "welcome", choice: "standard", own_text: "<p>Left over.</p>")

        version = edit.to_version

        expect(version.sections.first).to include("source" => "<p>Hello from {app_name}.</p>", "html" => "<p>Hello from Example Club.</p>")
      end
    end

    it "describes the standard wording just as the document does" do
      in_the_club do
        document = club_document

        version = described_class.start(document).to_version

        expect(version).to have_attributes(document.standard_version.slice(:policy, :sections, :facts))
      end
    end
  end

  describe "#publish" do
    def publishable_edit(agreement: "everyone", **attributes)
      described_class.start(PolicyDocument.find("code_of_conduct")).tap do |edit|
        edit.assign_attributes(agreement: agreement, **attributes)
      end
    end

    def published_since(version)
      message("published_since", name: version.publisher_name || message("someone"), number: version.number,
        date: I18n.l(version.published_at.to_date, format: :long))
    end

    def someone_publishes_after_the_checks
      allow(PolicyVersion).to receive(:from_sections).and_wrap_original do |original, *args, **options|
        create(:policy_version, number: 1) if PolicyVersion.none?
        original.call(*args, **options)
      end
    end

    def statements
      seen = []
      record = ->(*, payload) { seen << payload.slice(:sql, :cached) unless payload[:name] == "SCHEMA" }
      ActiveSupport::Notifications.subscribed(record, "sql.active_record") { yield }
      seen
    end

    it "saves the first version, with who published it and when" do
      freeze_time
      operator = create(:user, first_name: "Ana", last_name: "Ruiz")

      version = publishable_edit.publish(by: operator)

      expect(version).to be_persisted.and have_attributes(
        policy: "code_of_conduct", number: 1, published_at: Time.current, agreement_since: Time.current,
        publisher: operator, publisher_name: "Ana Ruiz"
      )
      expect(version.sections).to eq(PolicyDocument.find("code_of_conduct").standard_version.sections)
    end

    it "asks everyone again from the moment a new version is published" do
      create(:policy_version, number: 1, published_at: 2.days.ago, agreement_since: 2.days.ago)
      edit = publishable_edit(agreement: "everyone", note: "New rules")

      version = edit.publish(by: create(:user))

      expect(version).to have_attributes(number: 2, note: "New rules", agreement_since: version.published_at)
      expect(version.published_at).to be_within(1.minute).of(Time.current)
    end

    it "asks nobody again when the operator says so" do
      asked = create(:policy_version, number: 1, published_at: 2.days.ago, agreement_since: 2.days.ago)
      edit = publishable_edit(agreement: "nobody", note: "Fixed a typo")

      version = edit.publish(by: create(:user))

      expect(version.agreement_since).to eq(asked.agreement_since)
    end

    it "keeps the date of the standard wording when a first version asks nobody" do
      edit = publishable_edit(agreement: "nobody")

      version = edit.publish(by: create(:user))

      expect(version.agreement_since).to eq(User.code_of_conduct_revised_on.in_time_zone)
    end

    it "keeps today's date when a first version asks nobody on the day the standard wording is dated" do
      freeze_time
      allow(User).to receive(:code_of_conduct_revised_on).and_return(Date.current)
      edit = publishable_edit(agreement: "nobody")

      version = edit.publish(by: create(:user))

      expect(version.agreement_since).to eq(Time.current.beginning_of_day)
    end

    it "counts every agreement when a first version asks nobody and the standard wording is dated ahead" do
      allow(User).to receive(:code_of_conduct_revised_on).and_return(Date.tomorrow)
      edit = publishable_edit(agreement: "nobody")

      version = edit.publish(by: create(:user))

      expect(version.agreement_since).to eq(Time.zone.at(0))
    end

    it "counts from publishing when a first version asks nobody and the standard wording has no date" do
      allow(User).to receive(:code_of_conduct_revised_on).and_return(nil)
      edit = publishable_edit(agreement: "nobody")

      version = edit.publish(by: create(:user))

      expect(version.agreement_since).to eq(version.published_at)
    end

    def publish_content(agreement)
      edit = described_class.start(PolicyDocument.find("content"))
      edit.assign_attributes(agreement: agreement, note: "Clearer words")
      edit.publish(by: create(:user))
    end

    it "asks nobody while a policy with no standard date of its own has never asked anyone" do
      add_content_policy

      versions = Array.new(2) { publish_content("nobody") }

      expect(versions).to all(be_persisted.and(have_attributes(agreement_since: nil)))
    end

    it "asks from the moment such a policy first asks everyone, and keeps that date when a later version asks nobody" do
      add_content_policy
      publish_content("nobody")

      asking = publish_content("everyone")
      later = publish_content("nobody")

      expect([ asking, later ].map(&:agreement_since)).to eq([ asking.published_at, asking.published_at ])
    end

    describe "when the operator stops asking people to agree" do
      def edit_to_stop(policy) = described_class.start(PolicyDocument.find(policy)).tap { it.assign_attributes(agreement: "stop", note: "No need") }

      def owed_by(*members) = members.map(&:policies_owed)

      it "stops nobody any more, whether they had agreed or not" do
        conduct_required(false)
        add_content_policy
        publish_content("everyone")
        agreed, never_agreed = [ Time.current, nil ].map { create(:user, content_policy_accepted_at: it) }
        owed_before = owed_by(agreed, never_agreed)

        stopped = publish_content("stop")
        later = publish_content("nobody")

        expect(owed_before).to eq([ [], %w[content] ])
        expect([ stopped, later ]).to all(be_persisted.and(have_attributes(agreement_since: nil)))
        expect(owed_by(agreed, never_agreed)).to eq([ [], [] ])
      end

      it "asks everyone once asked again later, those who agreed long ago included" do
        conduct_required(false)
        add_content_policy
        publish_content("everyone")
        agreed, never_agreed = [ Time.current, nil ].map { create(:user, content_policy_accepted_at: it) }
        publish_content("stop")
        asks_again = described_class.start(PolicyDocument.find("content")).asks_again?

        publish_content("everyone")

        expect(asks_again).to be(false)
        expect(owed_by(agreed, never_agreed)).to eq([ %w[content], %w[content] ])
      end

      it "takes no such choice before people are asked, nor once they no longer are" do
        add_content_policy
        mistakes = -> { mistakes_in(edit_to_stop("content"), :publish) }

        unpublished = mistakes.call
        publish_content("nobody")
        never_asked = mistakes.call
        %w[everyone stop].each { |agreement| publish_content(agreement) }

        expect([ unpublished, never_asked, mistakes.call ]).to all(eq([ [ :base, message("no_agreement"), "agreement" ] ]))
      end

      it "takes no such choice for the code of conduct, which a setting turns on and off" do
        create(:policy_version)
        edit = edit_to_stop("code_of_conduct")

        expect(edit.publish(by: create(:user))).to be_nil
        expect(edit.errors.full_messages).to eq([ message("no_agreement") ])
      end

      it "only says who published since, when someone else stopped asking first" do
        add_content_policy
        publish_content("everyone")
        edit = edit_to_stop("content")
        newer = publish_content("stop")

        expect(edit.publish(by: create(:user))).to be_nil
        expect(edit.errors.full_messages).to eq([ published_since(newer) ])
        expect(edit.may_stop_asking?).to be(false)
      end
    end

    it "numbers a version after the one in the database, not after the number the form sent" do
      edit = publishable_edit(based_on: 3, note: "Shorter")

      version = edit.publish(by: create(:user))

      expect(version.number).to eq(1)
    end

    it "saves nothing while something is missing" do
      edit = publishable_edit(agreement: nil)

      result = edit.publish(by: create(:user))

      expect(result).to be_nil
      expect(edit.errors.full_messages).to eq([ message("no_agreement") ])
      expect(PolicyVersion.count).to eq(0)
    end

    it "saves nothing over a version published since the edit began" do
      edit = publishable_edit
      newer = create(:policy_version, number: 1)

      result = edit.publish(by: create(:user))

      expect(result).to be_nil
      expect(edit.errors.full_messages).to eq([ published_since(newer) ])
      expect(PolicyVersion.all).to eq([ newer ])
    end

    it "saves nothing over a version published while this one was being checked" do
      someone_publishes_after_the_checks
      edit = publishable_edit

      result = edit.publish(by: create(:user))

      expect(result).to be_nil
      expect(edit.errors.full_messages).to eq([ published_since(PolicyVersion.sole) ])
      expect(ActivityLog.where(action: "policy.published")).to be_empty
    end

    it "counts a number that is already taken as published since" do
      edit = publishable_edit
      newer = create(:policy_version, number: 1)
      unseen = ->(_policy) { }
      allow(PolicyVersion).to receive(:current).and_invoke(unseen, unseen, PolicyVersion.method(:current))

      result = edit.publish(by: create(:user))

      expect(result).to be_nil
      expect(edit.errors.full_messages).to eq([ published_since(newer) ])
      expect(PolicyVersion.all).to eq([ newer ])
    end

    it "reads the current version from the database first thing in the transaction, past the copy a request keeps" do
      operator = create(:user)
      create(:policy_version, number: 1)

      seen = PolicyVersion.cache do
        edit = publishable_edit(note: "Shorter")
        statements { edit.publish(by: operator) }
      end

      opened = seen.index { |statement| statement[:sql].start_with?("SAVEPOINT") }
      expect(seen[opened + 1][:sql]).to match(/\ASELECT .*policy_versions/)
      expect(seen[opened + 1][:cached]).to be_falsey
    end

    it "takes the time only after the read that may have waited" do
      freeze_time
      operator = create(:user)
      edit = publishable_edit
      allow(PolicyVersion).to receive(:current).and_wrap_original do |original, *args|
        original.call(*args).tap { travel 1.minute }
      end

      version = edit.publish(by: operator)

      expect(version.published_at).to eq(Time.current)
    end

    it "logs who published which version, for operators only" do
      operator = create(:user, first_name: "Ana", last_name: "Ruiz")
      workspace = create(:workspace)
      create(:policy_version, number: 1)

      version = publishable_edit(note: "Shorter").publish(by: operator)

      row = ActivityLog.find_by!(action: "policy.published")
      expect(row).to have_attributes(
        actor: operator, actor_name: "Ana Ruiz", trackable: version, visibility: "admin", workspace_id: nil,
        metadata: { "changes" => { I18n.t("code_of_conducts.show.title") => [ 1, 2 ] } }
      )
      expect(ActivityLog.for_operations_feed).to include(row)
      expect(ActivityLog.for_workspace_feed(workspace, projects: Project.all)).not_to include(row)
    end

    it "logs the first version as coming after number 0, the standard wording" do
      publishable_edit.publish(by: create(:user))

      changes = ActivityLog.find_by!(action: "policy.published").metadata["changes"]
      expect(changes.values).to eq([ [ 0, 1 ] ])
    end

    it "saves nothing when the log can't be written" do
      operator = create(:user)
      edit = publishable_edit
      allow(ActivityLog).to receive(:create!).and_raise(ActiveRecord::RecordInvalid)

      expect { edit.publish(by: operator) }.to raise_error(ActiveRecord::RecordInvalid)

      expect(PolicyVersion.count).to eq(0)
    end
  end

  describe "how long deleted things are kept" do
    def privacy_document
      PolicyDocument.new("privacy", "title" => "spec_words.title", "sections" => {
        "about" => { "heading" => "spec_words.about", "paragraphs" => [ "spec_words.hello" ] },
        "deleted" => { "heading" => "spec_words.deleted", "paragraphs" => [ { "deleted_after" => "spec_words.gone" } ], "setting" => "deleted_after" }
      })
    end

    def with_privacy_words
      I18n.backend.store_translations(I18n.default_locale, spec_words: {
        title: "Privacy", about: "About", hello: "Hello.", deleted: "Deleted things",
        gone: { days: "Gone after %{deleted_after}.", forever: "Kept while the app runs.", unreadable: "Not removed now." }
      })
      yield
    ensure
      I18n.backend.reload!
    end

    def deployed_with(value) = stub_const("ENV", ENV.to_h.merge("DELETED_RETENTION_DAYS" => value.to_s))

    def privacy_edit(**attributes)
      described_class.start(privacy_document).tap { |edit| edit.assign_attributes(note: "Changed", **attributes) }
    end

    def publish_time(time) = privacy_edit(deleted_after: time.to_s, keep_forever: "1").publish(by: create(:user))

    def kept_in(version) = version.settings.fetch("deleted_after").values_at("days", "before")

    it "starts from the time in force, whatever version it was opened from" do
      with_privacy_words do
        deployed_with(45)
        deployed = described_class.start(privacy_document).deleted_after
        first = publish_time(90)
        publish_time("forever")

        expect(deployed).to eq("45")
        expect(described_class.start(privacy_document, from: first).deleted_after).to eq("forever")
      end
    end

    it "starts with nothing chosen when the time in force can't be read, and wants a choice, for a preview too" do
      with_privacy_words do
        deployed_with("soon")
        edit = described_class.start(privacy_document)

        expect(edit.deleted_after).to be_nil
        expect([ mistakes_in(edit), mistakes_in(edit, :publish) ]).to all(eq([ [ :base, message("no_time"), "deleted_after" ] ]))
      end
    end

    it "takes whole days or forever, and nothing else" do
      with_privacy_words do
        refused = [ "", "0", "-1", "1.5", "30 days", "never", "9" * 9, "30\n7" ].reject { |value| mistakes_in(privacy_edit(deleted_after: value)).any? }
        taken = %w[1 45 99999 forever].select { |value| mistakes_in(privacy_edit(deleted_after: value)).empty? }

        expect(refused).to be_empty
        expect(taken).to eq(%w[1 45 99999 forever])
      end
    end

    it "offers each time its standard words mention" do
      deleted = { "heading" => "privacy_policy.deleted.heading", "setting" => "deleted_after", "paragraphs" => [ { "deleted_after" => "privacy_policy.deleted.body" } ] }
      sales = { "heading" => "privacy_policy.sales.heading", "paragraphs" => [ "privacy_policy.sales.body" ] }

      offered = [ deleted, sales ].map do |section|
        described_class.start(PolicyDocument.new("privacy", "sections" => { "only" => section })).offered_facts.keys & PolicyFacts::TIMES
      end

      expect(offered).to eq([ %w[deleted_after changes_kept], [] ])
    end

    it "offers the usual times and forever last, with the one in force and the one chosen where they belong" do
      with_privacy_words do
        usual = [ 7, 14, 30, 60, 90, 180, 365 ]
        deployed_with(30)
        plain = privacy_edit.times_offered
        deployed_with(45)

        expect(plain).to eq([ *usual, "forever" ])
        expect(privacy_edit(deleted_after: "400").times_offered).to eq([ 7, 14, 30, 45, 60, 90, 180, 365, 400, "forever" ])
        expect(privacy_edit(deleted_after: "soon").times_offered).to eq([ 7, 14, 30, 45, 60, 90, 180, 365, "forever" ])
      end
    end

    it "refuses a time while any stored version's time can't be read, says which one, and publishes once it is repaired" do
      with_privacy_words do
        publish_retention(0, before: 30, at: 1.day.ago, policy: "code_of_conduct")
        broken = PolicyVersion.sole
        title = PolicyDocument.find("code_of_conduct").title

        edit = privacy_edit(deleted_after: "30")

        expect(edit.publish(by: create(:user))).to be_nil
        expect(mistakes_in(edit, :publish)).to eq([ [ :base, message("broken_version", number: broken.number, name: title), nil ] ])
        expect(mistakes_in(privacy_edit(deleted_after: "30"))).to be_empty
        PolicyVersion.update_all(settings: { "deleted_after" => { "days" => 90, "before" => 30 } })
        expect(publish_time(30)).to be_persisted
      end
    end

    it "names a broken version by its key when the app no longer has that policy" do
      with_privacy_words do
        publish_retention("x", before: 30, at: 1.day.ago, policy: "old_rules")

        expect(mistakes_in(privacy_edit(deleted_after: "30"), :publish).first[1]).to include("old_rules")
      end
    end

    it "lets a policy without a time be published beside a broken version" do
      in_the_club do
        publish_retention(0, before: 30, at: 1.day.ago, policy: "privacy")
        edit = described_class.start(club_document)
        edit.agreement = "everyone"

        expect(edit.publish(by: create(:user))).to be_persisted
      end
    end

    describe "our own words that are still the standard ones" do
      def own_words_mistakes(time, text, context = :publish, included: "1")
        edit = privacy_edit(deleted_after: time, keep_forever: "1")
        edit.sections_attributes = {
          "about" => { choice: "standard", digest: edit.sections.first.digest }, "deleted" => { choice: "own", own_text: text, included: included }
        }
        mistakes_in(edit, context)
      end

      def another_time = [ [ :base, message("another_time", heading: "Deleted things"), "deleted_own_text" ] ]

      it "are refused when they are about another kind of time than the chosen one" do
        with_privacy_words do
          days, forever, unreadable = [ 30, "forever", nil ].map { privacy_document.sections.last.source(deleted_after: it) }

          expect([ [ "forever", days ], [ "30", forever ], [ "30", unreadable ], [ "forever", unreadable ] ].map { own_words_mistakes(*it) })
            .to all(eq(another_time))
          expect([ [ "60", days ], [ "forever", forever ] ].map { own_words_mistakes(*it) }).to all(be_empty)
        end
      end

      it "are found however the editor writes their HTML, and not once they are changed" do
        with_privacy_words do
          expect(own_words_mistakes("30", "<p><strong>Kept</strong>&nbsp;while the\n app runs.</p><p><br></p>")).to eq(another_time)
          expect(own_words_mistakes("30", "<p>Kept while the app runs, or 30 days.</p>")).to be_empty
        end
      end

      it "can wait while the section is off, and in a preview" do
        with_privacy_words do
          words = "<p>Kept while the app runs.</p>"

          expect(own_words_mistakes("30", words, included: "0")).to be_empty
          expect(own_words_mistakes("30", words, nil)).to be_empty
        end
      end

      it "are only called too deep to read when they are" do
        with_privacy_words do
          expect(own_words_mistakes("30", "<div>" * 500)).to eq([ [ :base, message("unreadable", heading: "Deleted things"), "deleted_own_text" ] ])
        end
      end
    end

    it "takes forever only with a confirmed reason when it isn't in force, and never stores the tick" do
      with_privacy_words do
        refused = [ "", "90", "soon" ].map do |deployed|
          deployed_with(deployed)
          [ nil, "0" ].map { mistakes_in(privacy_edit(deleted_after: "forever", keep_forever: it), :publish) }
        end
        confirmed = privacy_edit(deleted_after: "forever", keep_forever: "1").publish(by: create(:user))

        expect(refused.flatten(1)).to all(eq([ [ :base, message("no_reason"), "keep_forever" ] ]))
        expect(confirmed.attributes.to_json).not_to include("keep_forever")
      end
    end

    it "asks for no reason for a preview, for forever once in force, or for a number after it" do
      with_privacy_words do
        expect(mistakes_in(privacy_edit(deleted_after: "forever"))).to be_empty
        deployed_with("never")
        expect(mistakes_in(privacy_edit(deleted_after: "forever"), :publish)).to be_empty
        publish_time("forever")

        expect(%w[forever 30].map { mistakes_in(privacy_edit(deleted_after: it), :publish) }).to all(be_empty)
      end
    end

    [ [ "the default", "", 30 ], [ "a number", "90", 90 ], [ "never", "never", "forever" ], [ "a value it can't read", "soon", "forever" ] ]
      .each do |what, deployed, before|
      it "stores #{what} from the deploy setting as the time before the first version" do
        with_privacy_words do
          deployed_with(deployed)

          expect(kept_in(publish_time(60))).to eq([ 60, before ])
        end
      end
    end

    it "stores the time before each later version, changed or not, and no longer asks the deploy setting" do
      with_privacy_words do
        deployed_with(90)
        versions = [ publish_time(60), publish_time(60), publish_time("forever"), publish_time(7) ]

        expect(versions.map { |version| kept_in(version) }).to eq([ [ 60, 90 ], [ 60, 60 ], [ "forever", 60 ], [ 7, "forever" ] ])
      end
    end

    it "refuses the second of two at once, and the next version says the first one's time came before" do
      with_privacy_words do
        publish_time(90)
        late = privacy_edit(deleted_after: "7")
        first = privacy_edit(deleted_after: "14").publish(by: create(:user))

        expect(late.publish(by: create(:user))).to be_nil
        expect([ first, publish_time(60) ].map { |version| kept_in(version) }).to eq([ [ 14, 90 ], [ 60, 14 ] ])
      end
    end

    it "reads the time before only after the checks, past the copy a request keeps" do
      with_privacy_words do
        publish_time(90)
        edit = privacy_edit(deleted_after: "7")
        allow(PolicyVersion).to receive(:from_sections).and_wrap_original do |original, *args, **options|
          original.call(*args, **options).tap { create(:policy_version, policy: "another", settings: { "deleted_after" => { "days" => 180, "before" => 30 } }) }
        end

        version = PolicyVersion.cache { edit.publish(by: create(:user)) }

        expect(kept_in(version)).to eq([ 7, 180 ])
      end
    end

    it "fills in the time just chosen, not the one in force, in standard and in our own words" do
      with_privacy_words do
        publish_time(90)
        edit = privacy_edit(deleted_after: "60")
        submit(edit, "about", choice: "own", own_text: "<p>We wait {deleted_after}.</p>")

        version = edit.to_version

        expect(version.sections.pluck("html")).to eq([ "<p>We wait #{days_in_words(60)}.</p>", "<p>Gone after #{days_in_words(60)}.</p>" ])
        expect(version.facts).to eq("deleted_after" => days_in_words(60))
      end
    end

    it "uses the words for forever once it is chosen" do
      with_privacy_words do
        expect(privacy_edit(deleted_after: "forever").to_version.sections.last["html"]).to eq("<p>Kept while the app runs.</p>")
      end
    end

    it "doesn't take a chosen time for standard wording that changed" do
      with_privacy_words do
        edit = privacy_edit(deleted_after: "60")
        digests = described_class.start(privacy_document).sections.to_h { |section| [ section.key, { choice: "standard", digest: section.digest } ] }
        edit.sections_attributes = digests

        expect(mistakes_in(edit, :publish)).to be_empty
      end
    end

    it "keeps the time of a section that is switched off" do
      with_privacy_words do
        edit = privacy_edit(deleted_after: "60")
        edit.sections_attributes = edit.sections.to_h { |section| [ section.key, { choice: "standard", digest: section.digest } ] }
        section_in(edit, "deleted").included = "0"

        version = edit.publish(by: create(:user))

        expect(version.shown_sections.pluck("key")).to eq(%w[about])
        expect(kept_in(version).first).to eq(60)
      end
    end

    it "asks nobody to agree, and stores no date for it" do
      with_privacy_words do
        version = publish_time(60)

        expect(version).to be_persisted.and have_attributes(agreement_since: nil)
      end
    end

    it "stores no time in a policy that has no such section" do
      in_the_club do
        edit = described_class.start(club_document)
        edit.assign_attributes(agreement: "everyone", deleted_after: "7")

        expect(edit.publish(by: create(:user)).settings).to eq({})
      end
    end

    it "is never dated before the last one that held a time, even if the clock went back" do
      with_privacy_words do
        freeze_time
        ahead = 1.hour.from_now
        create(:policy_version, policy: "privacy", published_at: ahead, settings: { "deleted_after" => { "days" => 30, "before" => 90 } })
        create(:policy_version, published_at: ahead + 1.year)

        expect(publish_time(60).published_at).to eq(ahead)
      end
    end
  end

  it "has the real date when it holds no time, whatever the others say" do
    in_the_club do
      freeze_time
      create(:policy_version, policy: "privacy", published_at: 10.years.from_now, settings: { "deleted_after" => { "days" => 30, "before" => 90 } })
      edit = described_class.start(club_document)
      edit.agreement = "everyone"

      expect(edit.publish(by: create(:user)).published_at).to eq(Time.current)
    end
  end
end
