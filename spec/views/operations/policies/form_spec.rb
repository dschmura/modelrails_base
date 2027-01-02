require "rails_helper"

RSpec.describe "The form for editing a policy", type: :view do
  include PrivacyPolicyDocument

  def words(key, **values) = I18n.t("operations.policies.form.#{key}", **values)

  def mistake(key, **values) = I18n.t("policy_documents.policy_edit.#{key}", **values)

  def edit_with(policy: "code_of_conduct", **attributes)
    PolicyEdit.start(PolicyDocument.find(policy)).tap { |edit| edit.assign_attributes(attributes) }
  end

  # What the form sends for a section left on the standard wording.
  def as_shown(sections)
    sections.to_h { |section| [ section.key, { choice: "standard", digest: edit_with.sections.find { _1.key == section.key }.digest } ] }
  end

  def show(edit = edit_with)
    Capybara.string(render("operations/policies/versions/form", edit: edit, url: "/publish-here"))
  end

  def field(name) = "[name='policy_edit#{name}']"

  def section_field(key, name) = field("[sections_attributes][#{key}][#{name}]")

  def summary(page) = page.find("[data-slot='error-summary']")

  describe "a promise" do
    def document_with_a_promise(**options)
      said = { "heading" => "privacy_policy.sales.heading", "paragraphs" => [ "privacy_policy.sales.body" ] }
      PolicyDocument.new("privacy", "title" => "privacy_policy.title", **options.stringify_keys,
        "sections" => { "about" => said, "sales" => said.merge("promise" => true) })
    end

    # The sections that say so, by key.
    def said_in
      page = show(PolicyEdit.start(document_with_a_promise))
      %w[about sales].select { |key| page.has_css?("#policy_edit_#{key}_section [role=note]", text: words("promise")) }
    end

    def publish_sales(included, number:)
      sections = [ { "key" => "sales", "heading" => "Sales", "choice" => "standard", "included" => included, "source" => "", "html" => "" } ]
      create(:policy_version, policy: "privacy", number: number, sections: sections)
    end

    it "says what publishing it means until people can see it, and again once it is switched off" do
      unpublished = said_in
      publish_sales(true, number: 1)
      published = said_in
      publish_sales(false, number: 2)

      expect([ unpublished, published, said_in ]).to eq([ [ "sales" ], [], [ "sales" ] ])
    end

    it "is said once, before the sections, for a policy nobody sees until it is published" do
      edit = -> { PolicyEdit.start(document_with_a_promise(hidden_until_published: true)) }
      notes = ->(page) { %w[hidden promise].map { page.all("[role=note]", text: words(it)).size } }

      unpublished = show(edit.call)
      publish_sales(false, number: 1)
      published = show(edit.call)

      expect(unpublished).to have_css("[role=note]:has(~ div fieldset)", text: words("hidden"))
      expect([ unpublished, published ].map(&notes)).to eq([ [ 1, 0 ], [ 0, 1 ] ])
    end

    it "is never said before the sections for a policy people see already" do
      page = show(PolicyEdit.start(document_with_a_promise))

      expect(page).to have_no_text(words("hidden"))
    end
  end

  describe "its sections" do
    it "has a choice, an editor and a switch for each, under a heading" do
      page = show

      keys = described_sections.map(&:key)
      expect(keys.size).to be >= 2
      expect(page.all("fieldset legend h2").map(&:text)).to eq(described_sections.map(&:heading))
      keys.each do |key|
        expect(page).to have_css("input[type=radio]#{section_field(key, "choice")}", count: 2)
        expect(page).to have_css("lexxy-editor#{section_field(key, "own_text")}", visible: :all, count: 1)
        expect(page).to have_css("input[role=switch][value='1']#{section_field(key, "included")}", count: 1)
        expect(page).to have_css("input[type=hidden][value='0']#{section_field(key, "included")}", visible: :all, count: 1)
      end
    end

    it "sends to the address it is given, under ids of its own" do
      page = show

      expect(page).to have_css("form[action='/publish-here'][method=post]")
      ids = page.all("[id]", visible: :all).pluck(:id)
      expect(ids).to eq(ids.uniq)
    end

    it "shows what is chosen, written and switched off" do
      edit = edit_with(sections_attributes: { first_section.key => { choice: "own", own_text: "<p>Be kind.</p>", included: "0" } })

      page = show(edit)

      expect(page).to have_css("#{section_field(first_section.key, "choice")}[value=own][checked]")
      expect(page.find("lexxy-editor#{section_field(first_section.key, "own_text")}", visible: :all)[:value]).to eq("<p>Be kind.</p>")
      expect(page).to have_css("input[role=switch]#{section_field(first_section.key, "included")}:not([checked])")
      expect(page).to have_css("#{section_field(second_section.key, "choice")}[value=standard][checked]")
      expect(page).to have_css("input[role=switch]#{section_field(second_section.key, "included")}[checked]")
    end

    it "labels each editor with its section, so no two are called the same" do
      page = show

      labels = page.all("lexxy-editor", visible: :all).map { |editor| page.find("label[for='#{editor[:id]}']", visible: :all).text }
      expect(labels).to eq(described_sections.map { |section| words("own_label", heading: section.heading) })
      expect(labels).to eq(labels.uniq)
    end

    it "offers only what a policy can hold in the editor" do
      editors = show.all("lexxy-editor", visible: :all)

      expect(editors).to all(match_css("[attachments=false][tables=false][code-blocks=false][inline-code=false]"))
      expect(editors.map { |editor| JSON.parse(editor[:headings]) }.uniq).to eq([ [ "h3" ] ])
    end

    it "shows the standard wording as people read it" do
      allow(Operator).to receive(:contact).and_return("help@example.com")

      page = show

      standard = page.all("[data-standard-wording]").map { |words| words.text.squish }
      filled_in = PolicyDocument.find("code_of_conduct").standard_version.sections.pluck("html")
      expect(standard).to eq(filled_in.map { |html| Capybara.string(html).text.squish })
      expect(standard.join).not_to match(/[{}]/)
    end

    it "sends which standard wording it showed, and keeps that out of a draft" do
      edit = edit_with

      digests = show(edit).all("[name$='[digest]']", visible: :all)

      expect(digests.map(&:value)).to eq(edit.sections.map(&:digest))
      expect(digests).to all(match_css("input[type=hidden][data-form-draft-ignore]", visible: :all))
    end

    def hints(page)
      page.all("lexxy-editor", visible: :all).map { |editor| page.find("##{editor[:id]}-hint", visible: :all).text }
    end

    it "says what the app fills in, and what each becomes now" do
      allow(Operator).to receive(:contact).and_return("help@example.com")

      offered = hints(show)

      PolicyFacts.current.except(*PolicyFacts::TIMES).each do |name, value|
        expect(offered).to all(include(words("becomes", marker: "{#{name}}", phrase: value)))
      end
    end

    it "offers how long things are kept only in a policy with a section about that" do
      allow(DatabaseBackup).to receive(:destination).and_return(DatabaseBackup::Folder.new("/backups"))
      add_privacy_policy
      conduct = hints(show)
      privacy = hints(show(edit_with(policy: "privacy")))
      allow(DatabaseBackup).to receive(:destination).and_return(nil)
      without_backups = hints(show(edit_with(policy: "privacy")))

      expect(conduct.join).not_to match(/deleted_after|backups_kept/)
      expect(privacy).to all(include("{app_name}", "{deleted_after}", "{backups_kept}"))
      expect(without_backups).to all(include("{deleted_after}"))
      expect(without_backups.join).not_to include("{backups_kept}")
    end

    it "says what the time just chosen becomes, in the hints and in the standard wording" do
      add_privacy_policy
      kept = I18n.t("policy_documents.facts.days", count: 60)

      page = show(edit_with(policy: "privacy", deleted_after: "60"))

      expect(hints(page)).to all(include(words("becomes", marker: "{deleted_after}", phrase: kept)))
      expect(page.first("[data-standard-wording]")).to have_text(kept)
    end

    it "says what happens to a line about something that is missing" do
      allow(Operator).to receive(:contact).and_return(nil)

      page = show

      expect(page).to have_css("p[id$='-hint']", visible: :all, text: words("left_out", marker: "{operator_contact}"),
        count: described_sections.size)
    end
  end

  describe "a section with several wordings" do
    def show_wordings(**attributes)
      add_policy_with_wordings
      show(edit_with(policy: "cookies", **attributes))
    end

    def section(page, key) = page.find("#policy_edit_#{key}_section")

    # Each choice's label and what is said beside it.
    def choices_in(section)
      section.all("input[type=radio]").map do |radio|
        described_by = radio["aria-describedby"]
        [ section.find("label[for='#{radio[:id]}']").text, (section.find("##{described_by}").text if described_by) ]
      end
    end

    it "shows each one's label and words, filled in, so they can be compared" do
      page = show_wordings

      name = I18n.t("application.name")
      own = [ words("choices.own"), nil ]
      expect(choices_in(section(page, "use"))).to eq([
        [ wordings_words(:app_only), "#{wordings_words(:app_only_text)} #{wordings_words(:app_only_more)}" ],
        [ wordings_words(:ask), wordings_words(:ask_text, app_name: name) ], own
      ])
      expect(choices_in(section(page, "age")).map(&:last)).to eq([ *%i[thirteen_text sixteen_text].map { wordings_words(it, app_name: name) }, nil ])
      expect(section(page, "use")).to have_no_css("[data-standard-wording]")
    end

    it "marks each one's words with their language, and keeps what looks like markup as text" do
      add_policy_with_wordings
      reword_wording(:ask_text, "Use <b>bold</b> words.")

      described = section(show(edit_with(policy: "cookies")), "use").all("[id$=_description] > [lang='#{I18n.default_locale}']")

      expect(described.map(&:text)).to eq([ "#{wordings_words(:app_only_text)} #{wordings_words(:app_only_more)}", "Use <b>bold</b> words." ])
    end

    it "says nothing beside one whose words are about something the app doesn't have" do
      add_policy_with_wordings
      described = PolicyDocument.find("cookies")
      wordings = described.sections.first.wordings.merge("ask" => {
        "label" => "wordings_policy_words.ask", "paragraphs" => [ { "needs" => "no_operator_contact", "words" => "wordings_policy_words.ask_text" } ]
      })
      allow(described).to receive(:sections).and_return([ described.sections.first.with(wordings: wordings) ])
      allow(Operator).to receive(:contact).and_return("help@example.com")

      page = show(PolicyEdit.start(described))

      expect(choices_in(section(page, "use")).map(&:last)).to eq([ "#{wordings_words(:app_only_text)} #{wordings_words(:app_only_more)}", nil, nil ])
    end

    it "looks as it always did where there is only one" do
      leaving = section(show_wordings, "leaving")

      expect(choices_in(leaving)).to eq([ [ words("choices.standard"), nil ], [ words("choices.own"), nil ] ])
      expect(leaving.find("[data-standard-wording]")).to have_text(wordings_words(:leaving_text), exact: true)
    end

    it "has the first picked, or none where the operator has to pick" do
      page = show_wordings

      picked = %w[use age leaving].map { |key| section(page, key).all("input[type=radio][checked]").map(&:value) }

      expect(picked).to eq([ %w[app_only], [], %w[standard] ])
    end

    it "has what was picked" do
      page = show_wordings(sections_attributes: { use: { choice: "ask" }, age: { choice: "sixteen" } })

      picked = %w[use age].map { |key| section(page, key).find("input[type=radio][checked]").value }

      expect(picked).to eq(%w[ask sixteen])
    end

    it "shows its note to the operator, and no other section has one" do
      page = show_wordings

      expect(page.all("fieldset [role=note]").map { it.text.squish }).to eq([ wordings_words(:age_note) ])
      expect(section(page, "age")).to have_css("[role=note]")
    end

    it "says under its heading that one has to be picked, where the link moves focus" do
      add_policy_with_wordings
      edit = edit_with(policy: "cookies")
      edit.validate

      page = show(edit)

      message = mistake("no_choice", heading: wordings_words(:age))
      target = page.find(summary(page).find_link(message)[:href])
      expect(target[:id]).to eq("policy_edit_age_section")
      expect(page.find("##{target["aria-describedby"]}").text).to eq(message)
      expect(page.all("[role=radiogroup][aria-invalid=true]").size).to eq(1)
      expect(section(page, "age")).to have_css("[role=radiogroup][aria-invalid=true]")
    end
  end

  describe "a section with the table of cookies" do
    def show_cookies(**options)
      add_cookies_policy(**options)
      show(edit_with(policy: "cookies"))
    end

    def section(page, key) = page.find("#policy_edit_#{key}_section")

    it "shows the table and that it can't be edited, above the choice of words" do
      page = show_cookies

      list = section(page, "list")
      table = list.find(:table, I18n.t("policy_documents.version.cookies.caption"))
      expect(table.all("tbody th").map(&:text)).to eq(CookieList.rows.pluck("name"))
      expect(list).to have_css("p:has(~ div table)", exact_text: words("table"))
      expect(list).to have_css("div:has(table) ~ [role=radiogroup]")
      expect(section(page, "about")).to have_no_css("table")
      expect(section(page, "about")).to have_no_text(words("table"))
    end

    it "has no switch, and nothing a draft could switch it off with" do
      page = show_cookies

      expect(page).to have_css(section_field("about", "included"), visible: :all, count: 2)
      expect(page).to have_no_css(section_field("list", "included"), visible: :all)
      expect(section(page, "list")).to have_no_text(words("included"))
    end

    it "leaves no empty block where the standard wording has no words" do
      page = show_cookies(words_after_table: false)

      expect(section(page, "about")).to have_css("[data-standard-wording]")
      expect(section(page, "list")).to have_no_css("[data-standard-wording]")
    end
  end

  describe "what it says about the time already in force" do
    include RetentionPromises

    def show_privacy = show(edit_with(policy: "privacy"))

    it "counts every kind of thing that is kept forever, and is quiet when nothing is" do
      add_privacy_policy
      expect(show_privacy).to have_no_css("#policy_edit_kept_forever")
      publish_retention("forever", before: 30, at: 3.days.ago)
      publish_retention(30, before: "forever", at: 1.day.ago)
      %i[resource project workspace].each { |kind| create(kind).update_columns(discarded_at: 2.days.ago) }
      create(:project).update_columns(discarded_at: 1.hour.ago)

      page = show_privacy

      expect(page.find("#policy_edit_kept_forever").text.squish).to eq(words("kept.forever", count: 3))
    end

    it "counts one deletion once, and nothing that goes with a project deleted since" do
      add_privacy_policy
      publish_retention("forever", before: 30, at: 9.days.ago)
      workspace = create(:workspace)
      create_list(:project, 2, workspace: workspace)
      travel_to(8.days.ago) { workspace.reload.discard! }
      document = create(:resource).tap { it.update_columns(discarded_at: 8.days.ago) }
      publish_retention(30, before: "forever", at: 7.days.ago)
      document.project.update_columns(discarded_at: 6.days.ago)

      expect(show_privacy.find("#policy_edit_kept_forever").text.squish).to eq(words("kept.forever", count: 1))
    end

    it "says what still takes away something that is kept forever" do
      said = [ 1, 2 ].map { words("kept.forever", count: it) }

      expect(said).to all(include(*Vocabulary.tokens.values_at(:project, :workspace)))
    end

    it "says when the deploy setting is no longer used, and what it holds" do
      add_privacy_policy
      deploy_keeping("45")
      expect(show_privacy).to have_no_text("DELETED_RETENTION_DAYS")
      publish_retention(60, before: 45, at: 1.day.ago)

      page = show_privacy

      expect(page).to have_css("[role=note]", text: words("kept.unused", time: "45"))
    end
  end

  describe "the warning about never removing deleted things" do
    def warning(page) = page.find("[role=status] #policy_edit_forever_warning", visible: :all)

    def box(page) = page.first("input[type=checkbox]#policy_edit_keep_forever", visible: :all, minimum: 0)

    it "comes after the choice and before its box, in a region a screen reader listens to" do
      add_privacy_policy

      page = show(edit_with(policy: "privacy"))

      expect(warning(page)).to have_text(:all, words("kept.warning.title")).and have_text(:all, words("kept.warning.text"))
      expect(page.find("label[for=policy_edit_keep_forever]", visible: :all).text(:all)).to eq(words("kept.warning.confirm"))
      expect(box(page)["aria-describedby"]).to eq(warning(page)[:id])
      ids = page.all("select, #policy_edit_forever_warning, #policy_edit_keep_forever", visible: :all).pluck(:id)
      expect(ids).to eq(%w[policy_edit_deleted_after policy_edit_forever_warning policy_edit_keep_forever])
    end

    it "has never last, and picks it only when it is in force" do
      add_privacy_policy
      chosen = [ "", "never", "soon" ].map do |deployed|
        deploy_keeping(deployed)
        show(edit_with(policy: "privacy")).find("select")
      end

      expect(chosen.map(&:value)).to eq([ "30", "forever", "" ])
      expect(chosen.map { it.all("option").last.value }).to all(eq("forever"))
    end

    it "has no box once never is in force" do
      add_privacy_policy
      deploy_keeping("never")

      page = show(edit_with(policy: "privacy"))

      expect(warning(page)).to have_text(:all, words("kept.warning.title"))
      expect(box(page)).to be_nil
    end

    it "keeps the tick through a refusal, and out of a draft" do
      add_privacy_policy

      unticked, ticked = [ nil, "1" ].map { box(show(edit_with(policy: "privacy", deleted_after: "forever", keep_forever: it))) }

      expect([ unticked, ticked ].map(&:checked?)).to eq([ false, true ])
      expect(ticked).to match_css("[data-form-draft-ignore]", visible: :all)
    end
  end

  describe "the questions before publishing" do
    it "has nobody picked to agree again, and keeps what was picked" do
      expect(show).to have_css("input[type=radio]:not([checked])#{field("[agreement]")}", count: 2)

      page = show(edit_with(agreement: "nobody"))

      expect(page.find("#{field("[agreement]")}[checked]").value).to eq("nobody")
    end

    # Its heading, and each answer with what is said beside it.
    def agreement_question(page)
      question = page.find("#policy_edit_agreement").find(:xpath, "..")
      answers = question.all("input[type=radio]").to_h do |radio|
        [ radio.value, [ question.find("label[for='#{radio[:id]}']").text, question.find("##{radio["aria-describedby"]}").text ] ]
      end
      [ question.find("h2").text, answers ]
    end

    def first_question
      [ words("first_agreement.heading"), {
        "everyone" => [ words("first_agreement.everyone"), words("first_agreement.everyone_hint") ],
        "nobody" => [ words("first_agreement.nobody"), words("first_agreement.nobody_hint") ]
      } ]
    end

    def question_again
      [ words("agreement.heading"), {
        "everyone" => [ words("agreement.everyone"), words("agreement.everyone_hint") ],
        "nobody" => [ words("agreement.nobody"), words("agreement.nobody_hint") ]
      } ]
    end

    def question_or_stop
      heading, answers = question_again
      [ heading, answers.merge("stop" => [ words("agreement.stop"), words("agreement.stop_hint") ]) ]
    end

    it "asks whether people have to agree at all until they were asked once, and then whether they have to again or never" do
      add_content_policy(hidden_until_published: true)
      asked = -> { agreement_question(show(edit_with(policy: "content"))) }

      unpublished = asked.call
      create(:policy_version, policy: "content", number: 1, agreement_since: nil)
      never_asked = asked.call
      create(:policy_version, policy: "content", number: 2)
      asking = asked.call
      create(:policy_version, policy: "content", number: 3, agreement_since: nil)

      expect([ unpublished, never_asked, asking, asked.call ])
        .to eq([ first_question, first_question, question_or_stop, first_question ])
    end

    it "asks whether people have to agree again to the code of conduct, which asks them before anything is published" do
      unpublished = agreement_question(show)
      create(:policy_version)

      expect([ unpublished, agreement_question(show) ]).to all(eq(question_again))
    end

    it "asks the first question again, with nothing picked, when someone else stopped asking while the form was open" do
      add_content_policy
      create(:policy_version, policy: "content", number: 1)
      edit = edit_with(policy: "content", agreement: "stop", note: "No need")
      create(:policy_version, policy: "content", number: 2, agreement_since: nil)
      edit.validate(:publish)

      page = show(edit)

      expect(agreement_question(page)).to eq(first_question)
      expect(page).to have_no_css("#{field("[agreement]")}[checked]")
    end

    it "keeps the choice to stop asking, after a mistake elsewhere" do
      add_content_policy
      create(:policy_version, policy: "content")

      page = show(edit_with(policy: "content", agreement: "stop"))

      expect(page.find("#{field("[agreement]")}[checked]").value).to eq("stop")
    end

    it "asks nothing about agreeing for a policy nobody has to agree to" do
      add_privacy_policy

      page = show(edit_with(policy: "privacy"))

      expect(page).to have_css("fieldset legend h2", text: I18n.t("privacy_policy.deleted.heading"))
      expect(page).to have_no_css("[name*=agreement], [id*=agreement]", visible: :all)
      expect(page).to have_no_text(/agree/i)
    end

    it "asks what changed only when there is something to compare with" do
      expect(show).to have_no_css(field("[note]"))
      create(:policy_version)

      page = show(edit_with(note: "Shorter"))

      expect(page.find_field(words("note")).value.strip).to eq("Shorter")
    end

    it "marks what changed as required, to the eye and to a screen reader" do
      create(:policy_version)

      page = show

      expect(page.find_field(words("note"))).to match_css("[required][aria-required=true]")
      expect(page).to have_css("label[for=policy_edit_note] [aria-hidden=true]", text: "*")
    end

    it "says the standard wording isn't legal advice, and that a version stays readable" do
      allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(true)

      page = show

      expect(page).to have_text(words("advice"))
      expect(page).to have_text(words("stays"))
      expect(page).to have_no_text(words("stays_once_on"))
    end

    it "says while the setting is off that versions become public, for good, once it is on" do
      allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(false)

      page = show

      expect(page).to have_text(words("stays_once_on"))
      expect(page).to have_no_text(words("stays"))
    end
  end

  describe "what the app changed since the current version" do
    def publish_sections(sections) = create(:policy_version, number: 4, sections: sections)

    def standard_sections = PolicyDocument.find("code_of_conduct").standard_version.sections

    it "names each section that changed, before the sections, with a link to the version" do
      _, second, *rest = standard_sections
      photos = second.merge("key" => "photos", "heading" => "Photos")
      version = publish_sections([ second.merge("html" => "<p>Old words.</p>"), *rest, photos ])

      note = show.find("[role=note]:has(~ div fieldset)", text: words("differs.title"))

      expect(note).to have_text(words("differs.since", number: 4))
      expect(note.all("li").map(&:text)).to eq([
        words("differs.reworded", heading: second_section.heading),
        words("differs.added", heading: first_section.heading),
        words("differs.removed", heading: "Photos")
      ])
      expect(note).to have_css("a[target=_blank][href='#{operations_policy_version_path(version.document, version)}']",
        text: words("read_newer", number: 4))
    end

    it "says nothing when the app changed nothing" do
      publish_sections(standard_sections)

      expect(show).to have_no_text(words("differs.title"))
    end
  end

  describe "a draft kept in the browser" do
    it "is kept for the policy, and while someone types in an editor" do
      form = show.find("form")

      expect(form[:id]).to eq("policy_edit_code_of_conduct")
      expect(form["data-controller"]).to eq("form-draft")
      expect(form["data-action"].split).to contain_exactly(
        "input->form-draft#save", "change->form-draft#save", "lexxy:change->form-draft#save",
        "turbo:submit-end->form-draft#submitEnd"
      )
      expect(form).to have_css("[data-form-draft-target=notice]", visible: :all)
    end

    it "brings back the version it was written on, which a field of type hidden would not" do
      create(:policy_version, number: 4)

      based_on = show.find(field("[based_on]"), visible: :all)

      expect(based_on).to match_css("input[type=text][hidden][value='4']")
    end
  end

  describe "mistakes" do
    it "links each to its field, which says the same" do
      create(:policy_version)
      edit = edit_with(sections_attributes: as_shown(described_sections).merge(first_section.key => { choice: "own", own_text: "" }))
      edit.validate(:publish)

      page = show(edit)

      messages = [ mistake("empty", heading: first_section.heading), mistake("no_note"), mistake("no_agreement") ]
      expect(summary(page).all("li a").map(&:text)).to eq(messages)
      summary(page).all("li a").zip(messages).each do |link, message|
        target = page.find(link[:href].delete_suffix("-content"))
        described_by = target["aria-describedby"].split.map { |id| page.find("##{id}").text }
        expect(target["aria-invalid"]).to eq("true")
        expect(described_by).to include(message)
      end
    end

    it "links to what can take focus: the part of the editor people type in, or the whole question" do
      edit = edit_with(sections_attributes: { first_section.key => { choice: "own", own_text: "" } })
      edit.validate

      editor = show(edit).find(".policy-editor[aria-invalid]")
      expect(Capybara.string(rendered)).to have_link(href: "##{editor[:id]}-content")
      expect(Capybara.string(rendered)).to have_css("#policy_edit_agreement[tabindex='-1']")
    end

    it "puts everything wrong with a text under its editor" do
      edit = edit_with(sections_attributes: { first_section.key => { choice: "own", own_text: "<p>{city} {street}</p>" } })
      edit.validate

      page = show(edit)

      heading = first_section.heading
      unknown = %w[{city} {street}].map { |marker| mistake("unknown_word", heading: heading, marker: marker) }
      expect(page.find("#policy_edit_#{first_section.key}_own_text-error").text).to eq(unknown.join(" "))
    end

    it "says under a section's heading that it is new, where the link moves focus" do
      edit = edit_with(agreement: "nobody", sections_attributes: as_shown(described_sections.drop(1)))
      edit.validate(:publish)

      page = show(edit)

      message = mistake("not_seen", heading: first_section.heading)
      section = page.find(summary(page).find_link(message)[:href])
      expect(section[:tabindex]).to eq("-1")
      expect(page.find("##{section["aria-describedby"]}").text).to eq(message)
      expect(page).to have_css("fieldset[aria-describedby]", count: 1)
    end

    it "lists one about the whole policy without a link" do
      edit = edit_with(sections_attributes: described_sections.to_h { |section| [ section.key, { included: "0" } ] })
      edit.validate

      page = show(edit)

      expect(summary(page)).to have_css("li", exact_text: mistake("no_sections"))
      expect(summary(page)).to have_no_link
    end

    it "links to a version published since, in a new tab, and goes on from that one" do
      edit = edit_with(agreement: "everyone")
      newer = create(:policy_version, number: 1)
      edit.validate(:publish)

      page = show(edit)

      item = summary(page).find("li")
      expect(item).to have_text(edit.errors.first.message)
      expect(item).to have_css("a[target=_blank][href='#{operations_policy_version_path(newer.document, newer)}']",
        text: words("read_newer", number: 1))
      expect(page.find(field("[based_on]"), visible: :all).value).to eq("1")
      expect(page).to have_field(words("note"))
    end

    it "links to how a time the app can't read is repaired, in a new tab" do
      create(:policy_version, policy: "privacy").then { PolicyVersion.where(id: it.id).update_all(settings: { "deleted_after" => "soon" }) }
      edit = edit_with(policy: "privacy", deleted_after: "30")
      edit.validate(:publish)

      item = summary(show(edit)).find("li", text: mistake("broken_version", number: 1, name: edit.document.title))

      expect(item).to have_css("a[target=_blank][href='#{PolicyEdit::REPAIR_GUIDE}']", text: mistake("repair"))
    end

    it "lists none on a form just opened" do
      expect(show).to have_no_css("[data-slot='error-summary'], [aria-invalid]", visible: :all)
    end
  end
end
