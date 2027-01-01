require "rails_helper"

RSpec.describe "Operations policies", type: :request do
  def sign_in_agreed_operator
    allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(true)
    sign_in_new_operator(code_of_conduct_accepted_at: Time.current)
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
    [ { "key" => "about", "heading" => "About", "choice" => "own", "included" => true,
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

    it "leaves a version's words in the database" do
      sign_in_agreed_operator
      publish(1)
      reads = []

      ActiveSupport::Notifications.subscribed(->(event) { reads << event.payload[:sql] }, "sql.active_record") do
        open_page(operations_policies_path)
      end

      expect(reads.grep(/"publisher_name".*FROM "policy_versions"/).size).to eq(1)
      expect(reads.grep(/"sections"|SELECT "policy_versions"\.\*/)).to be_empty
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
      expect(rows.map { |row| row.find("a")[:href] })
        .to eq([ second, first ].map { |version| operations_policy_version_path(version.document, version) })
      names = [ I18n.t("operations.policies.no_name"), "Ana Ruiz" ]
      rows.zip(names).each do |row, name|
        expect(row).to have_css("p", exact_text: I18n.t("operations.policies.publisher", name: name))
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

    def about_text(page) = page.find("lexxy-editor[name*='[about]']", visible: :all)[:value]

    def about_choice(page) = page.find("input[type=radio][name*='[about]'][checked]").value

    def based_on(page) = page.find("input[type=text][name='policy_edit[based_on]']", visible: :all).value

    it "opens with the standard wording while nothing is published" do
      sign_in_agreed_operator

      page = open_editor

      expect(response).to have_http_status(:ok)
      expect(page.all("input[type=radio][checked]").map(&:value).uniq).to eq([ "standard" ])
      expect(about_text(page)).to eq(PolicyDocument.find("code_of_conduct").sections.first.source)
      expect(based_on(page)).to eq("0")
      expect(page).to have_css("form[action='#{operations_policy_versions_path("code-of-conduct")}'][method=post]")
    end

    it "opens with the current version once there is one" do
      sign_in_agreed_operator
      publish(1, sections: sections_reading("First."))
      publish(2, sections: sections_reading("Second."))

      page = open_editor

      expect([ about_choice(page), about_text(page), based_on(page) ]).to eq([ "own", "<p>Second.</p>", "2" ])
    end

    it "opens with an earlier version's words, still based on the current one" do
      sign_in_agreed_operator
      publish(1, sections: sections_reading("First."))
      publish(2, sections: sections_reading("Second."))

      page = open_editor(from: 1)

      expect([ about_choice(page), about_text(page), based_on(page) ]).to eq([ "own", "<p>First.</p>", "2" ])
    end

    it "is named after the policy, in the tab and on the page, and links back to the list" do
      sign_in_agreed_operator

      page = open_editor

      title = PolicyDocument.find("code_of_conduct").title
      expect(Capybara.string(response.body)).to have_title(I18n.t("operations.area.page_title", name: title), exact: true)
      expect(page).to have_css("h1", exact_text: title)
      expect(page).to have_link(I18n.t("operations.policies.index.title"), href: operations_policies_path)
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
end
