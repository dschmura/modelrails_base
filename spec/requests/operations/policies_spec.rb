require "rails_helper"

RSpec.describe "Operations policies", type: :request do
  include PrivacyPolicyDocument

  def sign_in_agreed_operator
    allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(true)
    sign_in_new_operator(code_of_conduct_accepted_at: Time.current, content_policy_accepted_at: Time.current)
  end

  def open_page(path)
    get path
    Capybara.string(response.body).find("main")
  end

  # Published without asking anyone to agree again, so the operator still gets in.
  def publish(number, **attributes)
    create(:policy_version, number: number, agreement_since: 1.day.ago, **attributes)
  end

  def sections_reading(text)
    [ { "key" => first_section.key, "heading" => "First", "choice" => "own", "included" => true,
        "source" => "<p>#{text}</p>", "html" => "<p>#{text}</p>" } ]
  end

  describe "the list" do
    it "shows an operator every policy" do
      sign_in_agreed_operator

      page = open_page(operations_policies_path)

      expect(response).to have_http_status(:ok)
      expect(page.all("li h2").map(&:text)).to eq(PolicyDocument.all.map(&:title))
      expect(page).to have_css("li", text: I18n.t("operations.policies.policy.standard"))
    end

    it "shows the newest version of each policy, whatever order they were published in" do
      sign_in_agreed_operator
      publish(2, publisher: create(:user, first_name: "Ana", last_name: "Ruiz"))
      publish(1, publisher: create(:user, first_name: "Ben", last_name: "Okoro"))
      publish(3, policy: "another", publisher: create(:user, first_name: "Cy", last_name: "Lind"))

      page = open_page(operations_policies_path)

      expect(page).to have_css("li", text: "Ana Ruiz", count: 1)
      expect(page).to have_no_text(/Ben Okoro|Cy Lind/)
    end

    it "leads to each policy's editor and history, and says which policy" do
      sign_in_agreed_operator

      page = open_page(operations_policies_path)

      PolicyDocument.all.each do |document|
        edit = "#{I18n.t("operations.policies.policy.edit")} #{document.title}"
        history = "#{I18n.t("operations.policies.policy.history")} #{document.title}"
        expect(page).to have_link(edit, href: new_operations_policy_version_path(document), exact: true)
        expect(page).to have_link(history, href: operations_policy_versions_path(document), exact: true)
      end
    end

    it "leads to the public page of a published version, only while people can see it" do
      sign_in_agreed_operator
      public_page = "#{I18n.t("operations.policies.policy.public_page")} #{PolicyDocument.find("code_of_conduct").title}"
      expect(open_page(operations_policies_path)).to have_no_link(public_page)
      version = publish(1)

      expect(open_page(operations_policies_path)).to have_link(public_page, href: policy_version_path(version.document, version), exact: true)

      allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(false)
      expect(open_page(operations_policies_path)).to have_no_link(public_page)
    end

    it "reads only the current version of each policy, and no more often for a long history" do
      sign_in_agreed_operator
      PolicyDocument.all.each { |document| publish(1, policy: document.key) }
      short = count_queries_touching("policy_versions") { open_page(operations_policies_path) }
      PolicyDocument.all.each { |document| (2..5).each { |number| publish(number, policy: document.key) } }

      long = count_queries_touching("policy_versions") { open_page(operations_policies_path) }

      expect(long).to eq(short)
      expect(short).to be_between(1, PolicyDocument.all.size * 8)
    end

    it "is not found by someone who isn't an operator" do
      sign_in(create(:user))

      get operations_policies_path

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "one version" do
    it "reads as it was published, though the setting is off and nobody else can open it" do
      sign_in_agreed_operator
      allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(false)
      first = publish(1, sections: sections_reading("Be kind."))
      publish(2, sections: sections_reading("Be kinder."))

      page = open_page(operations_policy_version_path(first.document, first))

      expect(response).to have_http_status(:ok)
      expect(page).to have_css("h1", exact_text: first.document.title)
      expect(page).to have_text("Be kind.")
      expect(page).to have_no_text("Be kinder.")
    end

    it "says which version it is, in the tab and on the page, and who published it" do
      sign_in_agreed_operator
      version = publish(1, publisher: create(:user, first_name: "Ana", last_name: "Ruiz"))

      page = open_page(operations_policy_version_path(version.document, version))

      number = I18n.t("policy_documents.history.number", number: 1)
      tab = I18n.t("operations.area.page_title", name: "#{version.document.title} · #{number}")
      expect(Capybara.string(response.body)).to have_title(tab, exact: true)
      expect(page).to have_css("p", exact_text: number)
      expect(page).to have_css("p", exact_text: I18n.t("operations.policies.publisher", name: "Ana Ruiz"))
    end

    it "says so when it is an earlier version" do
      sign_in_agreed_operator
      first = publish(1)
      publish(2)

      page = open_page(operations_policy_version_path(first.document, first))

      expect(page).to have_css("[role=note]", text: I18n.t("policy_documents.version.superseded"))
    end

    it "doesn't say that of the current one, whatever number another policy has reached" do
      sign_in_agreed_operator
      publish(1)
      current = publish(2)
      publish(3, policy: "another")

      page = open_page(operations_policy_version_path(current.document, current))

      expect(page).to have_css("h1")
      expect(page).to have_no_css("[role=note]")
    end

    it "links back to the list" do
      sign_in_agreed_operator
      version = publish(1)

      page = open_page(operations_policy_version_path(version.document, version))

      expect(page).to have_link(I18n.t("operations.policies.index.title"), href: operations_policies_path)
    end

    it "links an earlier one to the history and to the current one" do
      sign_in_agreed_operator
      first = publish(1)
      publish(2)
      third = publish(3)

      page = open_page(operations_policy_version_path(first.document, first))

      expect(page).to have_link(I18n.t("policy_documents.version.all"), href: operations_policy_versions_path(first.document))
      expect(page).to have_link(I18n.t("policy_documents.version.current"), href: operations_policy_version_path(first.document, third))
    end

    it "links the current one to the history, and not to itself" do
      sign_in_agreed_operator
      version = publish(1)

      page = open_page(operations_policy_version_path(version.document, version))

      expect(page).to have_link(I18n.t("policy_documents.version.all"), href: operations_policy_versions_path(version.document))
      expect(page).to have_no_link(href: operations_policy_version_path(version.document, version))
    end

    it "is not found under a number nobody published, or a policy that doesn't exist" do
      sign_in_agreed_operator
      version = publish(1)
      publish(2, policy: "another")

      get operations_policy_version_path(version.document, 2)
      expect(response).to have_http_status(:not_found)

      get operations_policy_version_path("unknown", 1)
      expect(response).to have_http_status(:not_found)
    end

    it "is not found by someone who isn't an operator" do
      version = publish(1)
      sign_in(create(:user))

      get operations_policy_version_path(version.document, version)

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "the history" do
    def open_history = open_page(operations_policy_versions_path("code-of-conduct"))

    it "lists versions newest first, each linked, with who published it" do
      sign_in_agreed_operator
      first = publish(1, publisher: create(:user, first_name: "Ana", last_name: "Ruiz"))
      second = publish(2, publisher: nil)

      page = open_history

      expect(response).to have_http_status(:ok)
      rows = page.all("ol > li")
      expect(rows.map { |row| row.first("a")[:href] })
        .to eq([ second, first ].map { |version| operations_policy_version_path(version.document, version) })
      names = [ I18n.t("operations.policies.no_name"), "Ana Ruiz" ]
      rows.zip(names).each do |row, name|
        expect(row).to have_css("p", exact_text: I18n.t("operations.policies.publisher", name: name))
      end
    end

    it "offers each version as a start for the next one, and says which" do
      sign_in_agreed_operator
      publish(1)
      publish(2)

      page = open_history

      page.all("ol > li").zip([ 2, 1 ]).each do |row, number|
        name = "#{I18n.t("operations.policies.start_from")} (#{I18n.t("policy_documents.history.number", number: number)})"
        expect(row).to have_link(name, href: new_operations_policy_version_path("code-of-conduct", from: number), exact: true)
      end
    end

    it "is named after the policy, in the tab and on the page, and links back to the list" do
      sign_in_agreed_operator

      page = open_history

      title = PolicyDocument.find("code_of_conduct").title
      name = "#{title} · #{I18n.t("policy_documents.history.heading")}"
      expect(Capybara.string(response.body)).to have_title(I18n.t("operations.area.page_title", name: name), exact: true)
      expect(page).to have_css("h1", exact_text: title)
      expect(page).to have_link(I18n.t("operations.policies.index.title"), href: operations_policies_path)
    end

    it "says so when nothing is published, whatever another policy has" do
      sign_in_agreed_operator
      publish(1, policy: "another")

      page = open_history

      expect(response).to have_http_status(:ok)
      expect(page).to have_css("p", exact_text: I18n.t("policy_documents.history.none"))
      expect(page).to have_no_css("ol")
    end

    it "opens while the setting is off" do
      sign_in_agreed_operator
      allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(false)
      publish(1)

      page = open_history

      expect(page).to have_css("ol > li", count: 1)
    end

    it "reads the versions no more often for a longer history" do
      sign_in_agreed_operator
      (1..2).each { |number| publish(number) }
      short = count_queries_touching("policy_versions") { open_history }
      (3..6).each { |number| publish(number) }

      long = count_queries_touching("policy_versions") { open_history }

      expect(short).to be_positive
      expect(long).to eq(short)
    end

    it "is not found for a policy that doesn't exist, or by someone who isn't an operator" do
      sign_in_agreed_operator
      get operations_policy_versions_path("unknown")
      expect(response).to have_http_status(:not_found)

      sign_in(create(:user, code_of_conduct_accepted_at: Time.current))
      get operations_policy_versions_path("code-of-conduct")
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "the editor" do
    def open_editor(**from) = open_page(new_operations_policy_version_path("code-of-conduct", **from))

    def first_text(page) = page.find("lexxy-editor[name*='[#{first_section.key}]']", visible: :all)[:value]

    def first_choice(page) = page.find("input[type=radio][name*='[#{first_section.key}]'][checked]").value

    def based_on(page) = page.find("input[type=text][name='policy_edit[based_on]']", visible: :all).value

    it "opens with the standard wording while nothing is published" do
      sign_in_agreed_operator

      page = open_editor

      expect(response).to have_http_status(:ok)
      expect(page.all("input[type=radio][checked]").map(&:value).uniq).to eq([ "standard" ])
      expect(first_text(page)).to eq(first_section.source)
      expect(based_on(page)).to eq("0")
      expect(page).to have_css("form[action='#{operations_policy_versions_path("code-of-conduct")}'][method=post]")
    end

    it "opens with the current version once there is one" do
      sign_in_agreed_operator
      publish(1, sections: sections_reading("First."))
      publish(2, sections: sections_reading("Second."))

      page = open_editor

      expect([ first_choice(page), first_text(page), based_on(page) ]).to eq([ "own", "<p>Second.</p>", "2" ])
    end

    it "opens with an earlier version's words, still based on the current one" do
      sign_in_agreed_operator
      publish(1, sections: sections_reading("First."))
      publish(2, sections: sections_reading("Second."))

      page = open_editor(from: 1)

      expect([ first_choice(page), first_text(page), based_on(page) ]).to eq([ "own", "<p>First.</p>", "2" ])
    end

    it "says it is for editing the policy, in the tab and on the page, and links back to the list" do
      sign_in_agreed_operator

      page = open_editor

      title = I18n.t("operations.policies.versions.new.title", title: PolicyDocument.find("code_of_conduct").title)
      expect(Capybara.string(response.body)).to have_title(I18n.t("operations.area.page_title", name: title), exact: true)
      expect(page).to have_css("h1", exact_text: title)
      expect(page).to have_link(I18n.t("operations.policies.index.title"), href: operations_policies_path)
    end

    it "has a button that shows a preview in a new tab" do
      sign_in_agreed_operator

      button = open_editor.find_button(I18n.t("operations.policies.form.preview"))

      expect(button[:formaction]).to eq(operations_policy_preview_path("code-of-conduct"))
      expect(button[:formtarget]).to eq("_blank")
      expect(button.text.squish).to end_with(I18n.t("modelrails_ui.link.new_tab"))
    end

    it "says so when it starts from an earlier version, and not otherwise" do
      sign_in_agreed_operator
      publish(1)
      publish(2)

      earlier = open_editor(from: 1)
      current = open_editor(from: 2)
      plain = open_editor

      expect(earlier).to have_css("[role=note]", text: I18n.t("operations.policies.versions.new.from", number: 1))
      [ current, plain ].each do |page|
        expect(page).to have_no_text(I18n.t("operations.policies.versions.new.from", number: 2))
        expect(page).to have_css("[role=note]", text: I18n.t("operations.policies.form.differs.title"))
      end
      expect(earlier).to have_no_text(I18n.t("operations.policies.form.differs.title"))
    end

    it "is not found for a policy or a version that doesn't exist, or by someone who isn't an operator" do
      sign_in_agreed_operator
      publish(1)
      publish(2, policy: "another")

      [ [ "unknown", {} ], [ "code-of-conduct", { from: 2 } ], [ "code-of-conduct", { from: "x" } ] ].each do |policy, from|
        get new_operations_policy_version_path(policy, **from)
        expect(response).to have_http_status(:not_found)
      end

      sign_in(create(:user, code_of_conduct_accepted_at: Time.current))
      get new_operations_policy_version_path("code-of-conduct")
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "publishing" do
    def open_form(policy = "code-of-conduct") = open_page(new_operations_policy_version_path(policy))

    # Everything a browser would send, by the names the page gave it. A later field replaces an earlier one.
    def fields_in(page)
      sent = page.find("form[id^=policy_edit]").all("input[name], select[name], textarea[name], lexxy-editor[name]", visible: :all).reject do |field|
        field[:type].in?(%w[radio checkbox]) && !field.checked?
      end
      sent.to_h { |field| [ field[:name], field.tag_name.in?(%w[textarea select]) ? field.value : field[:value] ] }.except("commit")
    end

    # `own:` is our own words for the first section.
    def fill(page, own: nil, **answers)
      values = answers.transform_keys { |name| "[#{name}]" }
      values.update("[#{first_section.key}][choice]" => "own", "[#{first_section.key}][own_text]" => own) if own
      name_ending = ->(ending) { page.first("[name$='#{ending}']", visible: :all)[:name] }
      fields_in(page).merge(values.transform_keys(&name_ending))
    end

    def send_form(fields, to: operations_policy_versions_path("code-of-conduct"))
      post to, params: fields
      Capybara.string(response.body)
    end

    def mistakes_on(page) = page.find("[data-slot='error-summary']").all("li").map { |item| item.text.squish }

    it "changes the public page, its date, the history and the log" do
      travel_to Time.zone.local(2027, 3, 9, 12)
      operator = sign_in_agreed_operator
      publish(1, published_at: 2.months.ago)

      send_form(fill(open_form, own: "<p>Be kind in {app_name}.</p>", note: "A kinder start", agreement: "nobody"))

      expect(response).to redirect_to(operations_policies_path)
      expect(flash[:notice]).to eq(I18n.t("operations.policies.versions.create.success", number: 2))
      public_page = open_page(code_of_conduct_path)
      expect(public_page).to have_css("p", exact_text: "Be kind in #{I18n.t("application.name")}.")
      expect(public_page).to have_css("time[datetime='2027-03-09']")
      history = open_page(policy_versions_path("code-of-conduct"))
      expect(history).to have_css("ol > li", count: 2)
      expect(history.first("ol > li")).to have_text("A kinder start")
      version = PolicyVersion.current("code_of_conduct")
      expect(version).to have_attributes(number: 2, publisher: operator)
      expect(ActivityLog.where(action: "policy.published").sole).to have_attributes(actor: operator, trackable: version)
    end

    it "can be read everywhere when its words are nested as deep as they may be, and the app's link adds a level" do
      allow(Operator).to receive(:contact).and_return("help@example.com")
      sign_in_agreed_operator
      deep = fill(open_form, own: "#{"<blockquote>" * 30}{operator_contact}#{"</blockquote>" * 30}", agreement: "nobody")

      preview = send_form(deep, to: operations_policy_preview_path("code-of-conduct"))
      send_form(deep)
      published = [ code_of_conduct_path, policy_version_path("code-of-conduct", 1), operations_policy_version_path("code-of-conduct", 1) ].map { open_page(it) }

      expect([ preview, *published ]).to all(have_css("#{"blockquote > " * 30}a", text: "help@example.com"))
    end

    it "says what is missing and keeps every other field" do
      sign_in_agreed_operator
      publish(1)
      fields = fill(open_form, own: "", note: "A kinder start", agreement: "nobody")

      page = send_form(fields)

      expect(response).to have_http_status(:unprocessable_content)
      heading = first_section.heading
      expect(mistakes_on(page)).to eq([ I18n.t("policy_documents.policy_edit.empty", heading: heading) ])
      expect(fields_in(page)).to eq(fields)
      expect(PolicyVersion.count).to eq(1)
    end

    it "still says what the app changed after a refusal, and leaves out what the operator changed" do
      sign_in_agreed_operator
      reworded, typed, *rest = PolicyDocument.find("code_of_conduct").standard_version.sections
      publish(1, sections: [ reworded.merge("html" => "<p>Old words.</p>"), typed, *rest ])
      fields = fields_in(open_form).merge(
        "policy_edit[sections_attributes][#{typed["key"]}][choice]" => "own",
        "policy_edit[sections_attributes][#{typed["key"]}][own_text]" => "<p>Typed.</p>"
      )

      page = send_form(fields)

      expect(response).to have_http_status(:unprocessable_content)
      note = page.find("[role=note]", text: I18n.t("operations.policies.form.differs.title"))
      expect(note.all("li").map(&:text)).to eq([ I18n.t("operations.policies.form.differs.reworded", heading: reworded["heading"]) ])
    end

    it "counts the mistakes in the tab" do
      sign_in_agreed_operator

      page = send_form(fields_in(open_form))

      heading = I18n.t("operations.policies.versions.new.title", title: PolicyDocument.find("code_of_conduct").title)
      title = I18n.t("operations.area.page_title", name: heading)
      expect(page).to have_title(I18n.t("errors.page_title_prefix", count: 1, title: title), exact: true)
    end

    it "warns when someone else published meanwhile, keeps every word, and then publishes over it" do
      sign_in_agreed_operator
      publish(1)
      fields = fill(open_form, own: "<p>Be kind.</p>", note: "A kinder start", agreement: "nobody")
      newer = publish(2, publisher: create(:user, first_name: "Ben", last_name: "Okoro"), published_at: Time.zone.local(2026, 3, 9, 12))

      page = send_form(fields)

      expect(response).to have_http_status(:unprocessable_content)
      date = I18n.l(Date.new(2026, 3, 9), format: :long)
      warning = I18n.t("policy_documents.policy_edit.published_since", name: "Ben Okoro", number: 2, date: date)
      expect(mistakes_on(page)).to match([ start_with(warning) ])
      expect(page).to have_css("a[target=_blank][href='#{operations_policy_version_path("code-of-conduct", newer)}']")
      expect(fields_in(page)).to eq(fields.merge("policy_edit[based_on]" => "2"))
      expect(PolicyVersion.count).to eq(2)

      send_form(fields_in(page))

      expect(response).to redirect_to(operations_policies_path)
      expect(PolicyVersion.current("code_of_conduct")).to have_attributes(number: 3, note: "A kinder start")
    end

    it "doesn't publish a section the form never showed, and does once it has" do
      sign_in_agreed_operator
      fields = fill(open_form, own: "<p>Be kind.</p>", agreement: "nobody")

      page = send_form(fields.reject { |name, _| name.include?("[#{second_section.key}]") })

      expect(response).to have_http_status(:unprocessable_content)
      warning = I18n.t("policy_documents.policy_edit.not_seen", heading: second_section.heading)
      expect(mistakes_on(page)).to eq([ warning ])
      expect(page).to have_css(page.find_link(warning)[:href], text: second_section.heading)
      expect(fields_in(page)).to eq(fields)
      expect(PolicyVersion.count).to eq(0)

      send_form(fields_in(page))

      expect(PolicyVersion.sole.sections.first["html"]).to eq("<p>Be kind.</p>")
    end

    it "doesn't publish standard wording that changed while the form was open, and does once it was shown" do
      sign_in_agreed_operator
      fields = fill(open_form, agreement: "nobody")
      reword(second_section, "Reworded meanwhile.")

      [ fields, fields.reject { |name, _| name.end_with?("[digest]") } ].zip([ [ second_section ], described_sections ]) do |sent, sections|
        page = send_form(sent)

        expect(response).to have_http_status(:unprocessable_content)
        warnings = sections.map { |section| I18n.t("policy_documents.policy_edit.reworded", heading: section.heading) }
        expect(mistakes_on(page)).to eq(warnings)
        expect(page.find(page.find_link(warnings.last)[:href]).text).to include(sections.last.heading)
      end
      expect(PolicyVersion.count).to eq(0)

      send_form(fields_in(send_form(fields)))

      expect(PolicyVersion.sole.sections.second["html"]).to include("Reworded meanwhile.")
    end

    it "publishes nothing when no section is sent at all" do
      sign_in_agreed_operator

      page = send_form(fill(open_form, agreement: "nobody").reject { |name, _| name.include?("[sections_attributes]") })

      expect(response).to have_http_status(:unprocessable_content)
      expect(mistakes_on(page).size).to eq(described_sections.size)
      expect(PolicyVersion.count).to eq(0)
    end

    it "says it is published and asks the operator to agree too, when they ask everyone" do
      sign_in_agreed_operator

      send_form(fill(open_form, own: "<p>Be kind.</p>", agreement: "everyone"))
      follow_redirect!

      expect(response).to redirect_to(agreement_page)
      page = open_page(agreement_page)
      expect(page).to have_css("p", exact_text: "Be kind.").and have_button(I18n.t("policy_agreements.show.agree"))
      expect(page).to have_css("[role=note]", exact_text: I18n.t("operations.policies.versions.create.success", number: 1))
    end

    it "saves only clean HTML, whatever is sent" do
      sign_in_agreed_operator
      sent = '<p onclick="steal()">Be kind.<script>steal()</script><img src="x" onerror="steal()"> <a href="javascript:steal()">Now</a></p>'

      send_form(fill(open_form, own: sent, agreement: "nobody"))

      expect(PolicyVersion.sole.sections.first["html"]).to eq("<p>Be kind. Now</p>")
      public_page = open_page(code_of_conduct_path)
      expect(public_page).to have_css("p", exact_text: "Be kind. Now")
      expect(public_page.native.to_html).not_to match(/steal/)
    end

    it "ignores a section that doesn't exist" do
      sign_in_agreed_operator
      made_up = { "policy_edit[sections_attributes][made_up][choice]" => "own", "policy_edit[sections_attributes][made_up][own_text]" => "Hi" }

      send_form(fill(open_form, agreement: "nobody").merge(made_up))

      expect(response).to redirect_to(operations_policies_path)
      expect(PolicyVersion.sole.sections.pluck("key")).to eq(described_sections.map(&:key))
    end

    it "shows the form again around a text that can't be read" do
      sign_in_agreed_operator
      fields = fill(open_form, own: "#{"<i>" * 31}Deep", agreement: "nobody")

      page = send_form(fields)

      expect(response).to have_http_status(:unprocessable_content)
      heading = first_section.heading
      expect(mistakes_on(page)).to eq([ I18n.t("policy_documents.policy_edit.unreadable", heading: heading) ])
      expect(fields_in(page)).to eq(fields)
    end

    def requests_the_form_cannot_send(fields)
      [
        {},
        fields.except("policy_edit[based_on]"),
        fields.merge("policy_edit[based_on]" => ""),
        fields.merge("policy_edit[based_on]" => "first"),
        fields.merge("policy_edit[agreement]" => "somebody"),
        fields.merge("policy_edit[sections_attributes][#{first_section.key}][choice]" => "made up")
      ]
    end

    it "refuses a request the form can't send" do
      sign_in_agreed_operator

      requests_the_form_cannot_send(fill(open_form, agreement: "nobody")).each do |sent|
        send_form(sent)
        expect(response).to have_http_status(:bad_request), "got #{response.status} for #{sent.inspect}"
      end
      expect(PolicyVersion.count).to eq(0)
    end

    describe "asking nobody to agree any more" do
      def content_versions = operations_policy_versions_path("content")

      it "is refused where the form doesn't offer it, in a preview too, and saves nothing" do
        add_content_policy
        sign_in_agreed_operator
        publish(1)
        publish(1, policy: "content", agreement_since: nil)
        addresses = %w[code-of-conduct content].product(%i[operations_policy_versions_path operations_policy_preview_path])

        answers = addresses.map do |policy, path|
          send_form(fill(open_form(policy), note: "No need", agreement: "stop"), to: public_send(path, policy))
          response.status
        end

        expect(answers).to eq([ 400 ] * 4)
        expect(PolicyVersion.count).to eq(2)
      end

      it "lets someone through who still has the page to agree open, and records nothing for them" do
        add_content_policy
        publish(1, policy: "content")
        member = create(:user, code_of_conduct_accepted_at: Time.current)
        sign_in(member)
        form = open_page(agreement_page).find_button(I18n.t("policy_agreements.show.agree")).ancestor("form")
        shown = form.all("input[name^=versions]", visible: :all).to_h { |input| [ input[:name], input[:value] ] }
        reset!
        sign_in_agreed_operator
        send_form(fill(open_form("content"), note: "No need", agreement: "stop"), to: content_versions)
        sign_in(member)

        post form[:action], params: shown

        expect(shown).to eq("versions[content]" => "1")
        expect(PolicyVersion.current("content")).to have_attributes(number: 2, agreement_since: nil)
        expect(response).to redirect_to(root_path)
        expect(member.reload.content_policy_accepted_at).to be_nil
        get edit_settings_profile_path
        expect(response).to have_http_status(:ok)
      end
    end

    def fill_wordings(page, **choices)
      names = choices.transform_keys { |key| "policy_edit[sections_attributes][#{key}][choice]" }
      fields_in(page).merge(names)
    end

    it "asks for a pick in a preview and when publishing, then publishes the wording that was picked" do
      add_policy_with_wordings
      sign_in_agreed_operator
      mistake = I18n.t("policy_documents.policy_edit.no_choice", heading: wordings_words(:age))

      preview = send_form(fill_wordings(open_form("cookies")), to: operations_policy_preview_path("cookies"))
      expect(preview).to have_css("li", exact_text: mistake)
      page = send_form(fill_wordings(open_form("cookies"), use: "ask"), to: operations_policy_versions_path("cookies"))
      expect(mistakes_on(page)).to eq([ mistake ])
      expect(page).to have_css(page.find_link(mistake)[:href], text: wordings_words(:age))
      send_form(fill_wordings(page, age: "sixteen"), to: operations_policy_versions_path("cookies"))

      expect(response).to redirect_to(operations_policies_path)
      expect(PolicyVersion.sole.sections.pluck("choice")).to eq(%w[ask sixteen standard])
    end

    it "leaves every wording unpicked when none was sent, as after recovering a draft whose wording is gone" do
      add_policy_with_wordings
      sign_in_agreed_operator
      sent = fill_wordings(open_form("cookies"), age: "sixteen").except("policy_edit[sections_attributes][use][choice]")

      page = send_form(sent, to: operations_policy_versions_path("cookies"))

      expect(mistakes_on(page)).to eq([ I18n.t("policy_documents.policy_edit.no_choice", heading: wordings_words(:use)) ])
      expect(page).to have_css("#policy_edit_use_section input[type=radio]:not([checked])", count: 3)
      expect(PolicyVersion.count).to eq(0)
    end

    it "doesn't publish a wording that changed while the form was open, and shows its new words beside it" do
      add_policy_with_wordings
      sign_in_agreed_operator
      sent = fill_wordings(open_form("cookies"), use: "ask", age: "sixteen")
      reword_wording(:ask_text, "We write to you first.")

      page = send_form(sent, to: operations_policy_versions_path("cookies"))

      expect(response).to have_http_status(:unprocessable_content)
      expect(mistakes_on(page)).to eq([ I18n.t("policy_documents.policy_edit.reworded", heading: wordings_words(:use)) ])
      picked = page.find("#policy_edit_use_section input[type=radio][checked]")
      expect(picked.value).to eq("ask")
      expect(page.find("##{picked["aria-describedby"]}")).to have_text("We write to you first.", exact: true)
      expect(PolicyVersion.count).to eq(0)
    end

    it "refuses a wording the section doesn't have" do
      add_policy_with_wordings
      sign_in_agreed_operator
      page = open_form("cookies")

      %w[standard thirteen].each do |choice|
        send_form(fill_wordings(page, use: choice, age: "sixteen"), to: operations_policy_versions_path("cookies"))
        expect(response).to have_http_status(:bad_request), choice
      end
      expect(PolicyVersion.count).to eq(0)
    end

    it "sends an operator to confirm who they are once that has run out, and saves nothing" do
      operator = sign_in_agreed_operator
      fields = fill(open_form, agreement: "nobody")
      operator.sessions.update_all(reauthenticated_at: nil)

      send_form(fields)

      expect(response).to redirect_to(new_settings_reauthentication_path)
      expect(PolicyVersion.count).to eq(0)
    end

    it "is not found by someone who isn't an operator, and saves nothing" do
      sign_in_agreed_operator
      fields = fill(open_form, agreement: "nobody")
      sign_in(create(:user, code_of_conduct_accepted_at: Time.current))

      send_form(fields)

      expect(response).to have_http_status(:not_found)
      expect(PolicyVersion.count).to eq(0)
    end

    describe "how long deleted things are kept" do
      def choose_time(time, **answers)
        fields_in(open_form("privacy")).merge("policy_edit[deleted_after]" => time).merge(answers.transform_keys { |name| "policy_edit[#{name}]" })
      end

      def chosen_on(page) = page.find("select[name='policy_edit[deleted_after]']").value

      def no_time = I18n.t("policy_documents.policy_edit.no_time")

      it "starts on the time in force and publishes the one chosen, which then counts" do
        sign_in_agreed_operator
        add_privacy_policy
        deploy_keeping("45")
        expect(chosen_on(open_form("privacy"))).to eq("45")

        send_form(choose_time("60"), to: operations_policy_versions_path("privacy"))

        expect(response).to redirect_to(operations_policies_path)
        expect(PolicyVersion.current("privacy").settings).to eq("deleted_after" => { "days" => 60, "before" => 45 })
        expect(DeletedRetention.in_force).to eq(60)
        expect(chosen_on(open_form("privacy"))).to eq("60")
      end

      it "keeps the choice, one the form doesn't list too, when something else is missing" do
        sign_in_agreed_operator
        add_privacy_policy
        create(:policy_version, policy: "privacy")

        pages = %w[90 400].map { send_form(choose_time(it), to: operations_policy_versions_path("privacy")) }

        expect(pages.map { mistakes_on(it) }).to all(eq([ I18n.t("policy_documents.policy_edit.no_note") ]))
        expect(pages.map { chosen_on(it) }).to eq(%w[90 400])
      end

      it "chooses nothing for the operator while the time in force can't be read, and says so at the field" do
        sign_in_agreed_operator
        add_privacy_policy
        deploy_keeping("soon")

        page = send_form(choose_time(chosen_on(open_form("privacy"))), to: operations_policy_versions_path("privacy"))

        expect(response).to have_http_status(:unprocessable_content)
        expect(mistakes_on(page)).to eq([ no_time ])
        field = page.find(page.find_link(no_time)[:href])
        expect(field[:name]).to eq("policy_edit[deleted_after]")
        expect(page.find("##{field["aria-describedby"].split.first}")).to have_text(no_time)
      end

      it "refuses never until the box is ticked, leads to the box, and keeps the choice and the tick" do
        sign_in_agreed_operator
        add_privacy_policy
        create(:policy_version, policy: "privacy")
        no_reason = I18n.t("policy_documents.policy_edit.no_reason")

        refused = send_form(choose_time("forever", note: "Kept"), to: operations_policy_versions_path("privacy"))
        ticked = send_form(choose_time("forever", keep_forever: "1"), to: operations_policy_versions_path("privacy"))

        expect(mistakes_on(refused)).to eq([ no_reason ])
        box = refused.find("input[type=checkbox][name='policy_edit[keep_forever]'][aria-invalid=true]:not([checked])")
        expect(refused.find_link(no_reason)[:href]).to eq("##{box[:id]}")
        expect(refused.find("##{box["aria-describedby"].split.first}").text).to eq(no_reason)
        expect([ chosen_on(refused), refused.find("#policy_edit_note").value.strip ]).to eq([ "forever", "Kept" ])
        expect(mistakes_on(ticked)).to eq([ I18n.t("policy_documents.policy_edit.no_note") ])
        expect(ticked.find("#policy_edit_keep_forever")).to be_checked
        expect(PolicyVersion.count).to eq(1)
      end

      it "shows the words for the chosen time in the preview" do
        sign_in_agreed_operator
        add_privacy_policy

        page = send_form(choose_time("90"), to: operations_policy_preview_path("privacy"))

        expect(page).to have_css("p", text: I18n.t("policy_documents.facts.days", count: 90))
        expect(PolicyVersion.count).to eq(0)
      end

      it "says the chosen time beside our own words, in the preview and once published" do
        sign_in_agreed_operator
        add_privacy_policy
        own = { "sections_attributes][deleted][choice" => "own", "sections_attributes][deleted][own_text" => "<p>Ask us.</p>" }
        line = I18n.t("policy_documents.version.kept.days", time: I18n.t("policy_documents.facts.days", count: 90))

        preview = send_form(choose_time("90", **own), to: operations_policy_preview_path("privacy"))
        send_form(choose_time("90", **own), to: operations_policy_versions_path("privacy"))
        published = open_page(operations_policy_version_path("privacy", 1))

        expect([ preview, published ]).to all(have_css("h2 + p", exact_text: line))
      end

      [ [ "isn't sent", {} ], [ "is sent as a list", { "policy_edit[deleted_after][]" => "90" } ],
        [ "is sent as a group", { "policy_edit[deleted_after][days]" => "90" } ] ].each do |what, sent|
        it "publishes nothing, and chooses nothing, when the time #{what}" do
          sign_in_agreed_operator
          add_privacy_policy
          fields = fields_in(open_form("privacy")).except("policy_edit[deleted_after]").merge(sent)

          page = send_form(fields, to: operations_policy_versions_path("privacy"))

          expect(response).to have_http_status(:unprocessable_content)
          expect(mistakes_on(page)).to eq([ no_time ])
          expect(chosen_on(page)).to eq("")
          expect(PolicyVersion.count).to eq(0)
        end
      end

      it "isn't asked in a policy with no such section" do
        sign_in_agreed_operator

        expect(open_form).to have_no_css("select")
      end
    end

    describe "the preview" do
      def preview(fields) = send_form(fields, to: operations_policy_preview_path("code-of-conduct"))

      it "shows the new words filled in, before the note and the agreement are decided, and changes nothing" do
        sign_in_agreed_operator
        publish(1)
        public_words = open_page(code_of_conduct_path).text
        fields = fill(open_form, own: "<p>Be kind in {app_name}.</p>")

        page = preview(fields)

        expect(response).to have_http_status(:ok)
        expect(page).to have_css("[role=note]", text: I18n.t("policy_documents.version.preview"))
        expect(page).to have_css("p", exact_text: "Be kind in #{I18n.t("application.name")}.")
        expect(page).to have_no_css("nav[aria-label='#{I18n.t("operations.area.nav_label")}']")
        expect(PolicyVersion.count).to eq(1)
        expect(ActivityLog.where(action: "policy.published")).to be_empty
        expect(open_page(code_of_conduct_path).text).to eq(public_words)
      end

      it "lists a mistake in the text instead" do
        sign_in_agreed_operator

        page = preview(fill(open_form, own: ""))

        expect(response).to have_http_status(:unprocessable_content)
        heading = first_section.heading
        expect(page.all("[role=alert] li").map(&:text)).to eq([ I18n.t("policy_documents.policy_edit.empty", heading: heading) ])
      end

      it "cleans the HTML as publishing does" do
        sign_in_agreed_operator

        page = preview(fill(open_form, own: '<p onclick="steal()">Be kind.<script>steal()</script></p>'))

        expect(page).to have_css("p", exact_text: "Be kind.")
        expect(response.body).not_to include("steal")
      end

      it "refuses a request the form can't send" do
        sign_in_agreed_operator

        requests_the_form_cannot_send(fill(open_form)).each do |sent|
          preview(sent)
          expect(response).to have_http_status(:bad_request), "got #{response.status} for #{sent.inspect}"
        end
      end

      it "sends an operator to confirm who they are once that has run out, then back to the editor" do
        operator = sign_in_agreed_operator
        fields = fill(open_form)
        operator.sessions.update_all(reauthenticated_at: nil)
        editor = new_operations_policy_version_path("code-of-conduct")

        post operations_policy_preview_path("code-of-conduct"), params: fields, headers: { "Referer" => "http://www.example.com#{editor}" }

        expect(response).to redirect_to(new_settings_reauthentication_path)
        expect(session[:return_to_after_reauthentication]).to eq(editor)
      end

      it "is not found for a policy that doesn't exist, or by someone who isn't an operator" do
        sign_in_agreed_operator
        fields = fill(open_form)
        send_form(fields, to: operations_policy_preview_path("unknown"))
        expect(response).to have_http_status(:not_found)

        sign_in(create(:user, code_of_conduct_accepted_at: Time.current))
        preview(fields)
        expect(response).to have_http_status(:not_found)
      end
    end
  end
end
