require "rails_helper"

RSpec.describe "Reading a policy's published versions", type: :request do
  def code_of_conduct(required: true)
    allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(required)
    PolicyDocument.find("code_of_conduct")
  end

  def read(path)
    get path
    Capybara.string(response.body)
  end

  def publish(number, text: "Words #{number}", **attributes)
    section = { "key" => "about", "heading" => "About", "choice" => "own", "included" => true,
                "source" => "<p>#{text}</p>", "html" => "<p>#{text}</p>" }
    create(:policy_version, number: number, sections: [ section ], **attributes)
  end

  def number_of(version) = I18n.t("policy_documents.history.number", number: version.number)

  describe "the list" do
    it "shows a visitor every version, newest first, each linked" do
      document = code_of_conduct
      first = publish(1)
      second = publish(2, note: "Added photos")

      page = read(policy_versions_path(document))

      expect(response).to have_http_status(:ok)
      expect(page.all("ol > li a").map { |link| [ link.text, link[:href] ] })
        .to eq([ [ number_of(second), policy_version_path(document, second) ], [ number_of(first), policy_version_path(document, first) ] ])
      expect(page).to have_text("Added photos")
    end

    it "is named after the policy, in the tab and on the page" do
      document = code_of_conduct
      publish(1)

      page = read(policy_versions_path(document))

      expect(page).to have_title(I18n.t("policy_documents.history.heading_html", title: document.title), exact: true)
      expect(page).to have_css("h1", exact_text: document.title, count: 1)
    end

    it "never names the publisher" do
      document = code_of_conduct
      publish(1, publisher: create(:user, first_name: "Zebedee", last_name: "Quill"))

      page = read(policy_versions_path(document))

      expect(page).to have_css("ol > li", count: 1)
      expect(response.body).not_to match(/Zebedee|Quill/)
    end

    it "is not found while nothing is published" do
      document = code_of_conduct

      get policy_versions_path(document)

      expect(response).to have_http_status(:not_found)
    end

    it "leaves out another policy's versions" do
      document = code_of_conduct
      publish(1)
      publish(1, policy: "another", note: "Somewhere else")

      page = read(policy_versions_path(document))

      expect(page).to have_css("ol > li", count: 1)
      expect(page).to have_no_text("Somewhere else")
    end
  end

  describe "one version" do
    it "shows a visitor an earlier one as it read, and says it is an earlier one" do
      document = code_of_conduct
      first = publish(1, text: "Be kind.")
      publish(2, text: "Be kinder.")

      page = read(policy_version_path(document, first))

      expect(response).to have_http_status(:ok)
      expect(page).to have_text("Be kind.")
      expect(page).to have_no_text("Be kinder.")
      expect(page).to have_css("[role=note]", text: I18n.t("policy_documents.version.superseded"))
    end

    it "shows the current one without that note" do
      document = code_of_conduct
      publish(1, text: "Be kind.")
      second = publish(2, text: "Be kinder.")

      page = read(policy_version_path(document, second))

      expect(page).to have_text("Be kinder.")
      expect(page).to have_no_text(I18n.t("policy_documents.version.superseded"))
    end

    it "says which version it is, in the tab and on the page" do
      document = code_of_conduct
      first = publish(1)

      page = read(policy_version_path(document, first))

      expect(page).to have_title("#{document.title} · #{number_of(first)}", exact: true)
      expect(page).to have_css("main p", exact_text: number_of(first))
    end

    it "links an earlier one to the list and to the current one" do
      document = code_of_conduct
      first = publish(1)
      publish(2)
      third = publish(3)

      page = read(policy_version_path(document, first))

      expect(page).to have_link(I18n.t("policy_documents.version.all"), href: policy_versions_path(document))
      expect(page).to have_link(I18n.t("policy_documents.version.current"), href: policy_version_path(document, third))
    end

    it "links the current one to the list, and not to itself" do
      document = code_of_conduct
      publish(1)
      second = publish(2)

      page = read(policy_version_path(document, second))

      expect(page).to have_link(I18n.t("policy_documents.version.all"), href: policy_versions_path(document))
      expect(page).to have_no_link(href: policy_version_path(document, second))
    end

    it "reads the current one once, however many came before" do
      document = code_of_conduct
      first = publish(1)
      publish(2)
      publish(3)

      queries = count_queries_touching("policy_versions") { read(policy_version_path(document, first)) }

      expect(response).to have_http_status(:ok)
      expect(queries).to eq(2)
    end

    it "never names the publisher" do
      document = code_of_conduct
      first = publish(1, publisher: create(:user, first_name: "Zebedee", last_name: "Quill"))
      publish(2)

      page = read(policy_version_path(document, first))

      expect(page).to have_text("Words 1")
      expect(response.body).not_to match(/Zebedee|Quill/)
    end

    it "is not found while nothing is published" do
      document = code_of_conduct

      get policy_version_path(document, 1)

      expect(response).to have_http_status(:not_found)
    end

    it "is not found under a number nobody published" do
      document = code_of_conduct
      publish(1)

      get policy_version_path(document, 2)

      expect(response).to have_http_status(:not_found)
    end

    [ "2abc", "0", "-1", "02", "2.5", "2.json", "2%0A", "latest", "9" * 40 ].each do |number|
      it "is not found at #{number}, which is not a version's address" do
        code_of_conduct
        publish(1)
        publish(2)

        get "/policies/code-of-conduct/versions/#{number}"

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe "who can read them, and when" do
    it "has neither page for a policy that doesn't exist" do
      code_of_conduct
      publish(1)

      get "/policies/unknown/versions"
      expect(response).to have_http_status(:not_found)

      get "/policies/unknown/versions/1"
      expect(response).to have_http_status(:not_found)
    end

    it "has neither page while the code of conduct is switched off" do
      document = code_of_conduct(required: false)
      first = publish(1)

      get policy_versions_path(document)
      expect(response).to have_http_status(:not_found)

      get policy_version_path(document, first)
      expect(response).to have_http_status(:not_found)
    end

    it "lets someone who still has to agree read both, without navigation that would lead nowhere" do
      document = code_of_conduct
      first = publish(1)
      sign_in(create(:user))

      [ policy_versions_path(document), policy_version_path(document, first) ].each do |path|
        page = read(path)

        expect(response).to have_http_status(:ok)
        expect(page).to have_css("h1", exact_text: document.title)
        expect(page).to have_no_button(I18n.t("navigation.sign_out"), exact: true)
      end
    end

    it "gives someone who still has to agree a way back to the page where they can" do
      document = code_of_conduct
      first = publish(1)
      sign_in(create(:user))

      [ policy_versions_path(document), policy_version_path(document, first) ].each do |path|
        page = read(path)

        expect(page.find("main")).to have_link(I18n.t("policy_documents.agreement.read"), href: policy_agreement_path, exact: true)
      end
    end

    it "leaves that link out for a visitor and for someone who has agreed" do
      document = code_of_conduct
      first = publish(1)
      paths = [ policy_versions_path(document), policy_version_path(document, first) ]

      as_visitor = paths.map { |path| read(path) }
      sign_in(create(:user, code_of_conduct_accepted_at: Time.current))
      as_member = paths.map { |path| read(path) }

      (as_visitor + as_member).each do |page|
        expect(page).to have_css("h1", exact_text: document.title)
        expect(page.find("main")).to have_no_link(href: policy_agreement_path)
      end
    end

    it "keeps the app's navigation for someone who has agreed" do
      document = code_of_conduct
      publish(1)
      sign_in(create(:user, code_of_conduct_accepted_at: Time.current))

      page = read(policy_versions_path(document))

      expect(page).to have_button(I18n.t("navigation.sign_out"), exact: true)
    end

    it "keeps it, and their theme, on a policy of another kind while nobody is asked to agree" do
      code_of_conduct(required: false)
      another = PolicyDocument.new("another", { "sections" => {} })
      allow(another).to receive(:title).and_return("Another policy")
      allow(PolicyDocument).to receive(:find).with("another").and_return(another)
      publish(1, policy: "another")
      member = create(:user)
      member.preferences!.update!(theme: "dark")
      sign_in(member)

      page = read(policy_versions_path("another"))

      expect(page).to have_css("h1", exact_text: "Another policy")
      expect(page).to have_button(I18n.t("navigation.sign_out"), exact: true)
      expect(page).to have_css("html[data-theme-theme-value=dark]")
    end

    it "lets someone who hasn't finished onboarding read both" do
      document = code_of_conduct
      first = publish(1)
      member = create(:user, onboarded_at: nil, code_of_conduct_accepted_at: Time.current)
      sign_in(member)
      # The check lets through anyone whose session isn't loaded yet, so it is loaded here.
      allow(TenancyConfig).to receive(:none?) { Current.session ||= member.sessions.sole }

      get policy_versions_path(document)
      expect(response).to have_http_status(:ok)

      get policy_version_path(document, first)
      expect(response).to have_http_status(:ok)
    end

    it "leaves an address under /policies to an app that draws its own" do
      names = Rails.application.routes.routes.map(&:name)

      # The app draws root in its own file, which has to come before the template's policies.
      expect(names.index("root")).to be < names.index("policy_versions")
    end
  end
end
