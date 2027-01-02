require "rails_helper"

RSpec.describe "Reading a policy", type: :request do
  def ask_for_agreement(required: true)
    allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(required)
  end

  def open_page(path)
    get path
    Capybara.string(response.body)
  end

  def publish(number, text: "Words #{number}", policy: "privacy")
    section = { "key" => "about", "heading" => "About", "choice" => "own", "included" => true,
                "source" => "<p>#{text}</p>", "html" => "<p>#{text}</p>" }
    create(:policy_version, policy: policy, number: number, sections: [ section ])
  end

  def title = PolicyDocument.find("privacy").title

  describe "the privacy page" do
    it "is at /privacy, where the cookie banner leads" do
      expect([ privacy_policy_path, Biscuit.configuration.privacy_policy_url ]).to all(eq("/privacy"))
    end

    it "shows a visitor the standard wording while nothing is published" do
      page = open_page("/privacy")

      expect(response).to have_http_status(:ok)
      expect(page).to have_title(title, exact: true)
      expect(page).to have_css("h1", exact_text: title, count: 1)
      shown = PolicyDocument.find("privacy").standard_version.shown_sections.pluck("heading")
      expect(page.all("main h2").map(&:text)).to eq(shown).and(be_present)
      expect(page.find("main")).to have_no_link(href: policy_versions_path("privacy"))
      expect(page.find("main")).to have_no_css("time")
    end

    it "shows the newest published version, its date and the way to the others" do
      publish(1)
      version = publish(2)
      publish(3, policy: "another", text: "Somewhere else")

      page = open_page("/privacy")

      expect(page.find("main")).to have_css("p", exact_text: "Words 2")
      expect(page.find("main")).to have_no_text(/Words 1|Somewhere else/)
      expect(page.find("main")).to have_css("time[datetime='#{version.published_at.to_date.iso8601}']")
      expect(page.find("main")).to have_link(I18n.t("policy_documents.version.all"), href: policy_versions_path("privacy"))
    end

    it "opens for someone who still has to agree, leads back to where they can, and asks nothing itself" do
      ask_for_agreement
      sign_in(create(:user))

      page = open_page("/privacy")

      expect(response).to have_http_status(:ok)
      expect(page.find("main")).to have_link(I18n.t("policy_documents.agreement.read"), href: code_of_conduct_path, exact: true)
      expect(page.find("main")).to have_no_button
      expect(page).to have_no_button(I18n.t("navigation.sign_out"), exact: true)
    end

    it "has no such link for someone who agreed, who keeps the app's navigation" do
      ask_for_agreement
      sign_in(create(:user, code_of_conduct_accepted_at: Time.current))

      page = open_page("/privacy")

      expect(page.find("main")).to have_no_link(href: code_of_conduct_path)
      expect(page).to have_button(I18n.t("navigation.sign_out"), exact: true)
    end

    it "opens for someone who hasn't finished onboarding" do
      member = create(:user, onboarded_at: nil)
      sign_in(member)
      # The check lets through anyone whose session isn't loaded yet, so it is loaded here.
      allow(TenancyConfig).to receive(:none?) { Current.session ||= member.sessions.sole }

      get "/privacy"

      expect(response).to have_http_status(:ok)
    end

    it "opens for Turbo, which asks for a stream or a page" do
      get "/privacy", headers: { "Accept" => "text/vnd.turbo-stream.html, text/html, application/xhtml+xml" }

      expect(response).to have_http_status(:ok)
    end

    %w[json turbo_stream xml].each do |format|
      it "answers .#{format} as the code of conduct does, whoever asks" do
        ask_for_agreement
        answers = -> { %w[/privacy /code-of-conduct].map { |path| get("#{path}.#{format}") } }

        as_visitor = answers.call
        sign_in(create(:user))
        as_member = answers.call

        expect([ as_visitor, as_member ]).to all(satisfy { |privacy, conduct| privacy == conduct && privacy >= 400 })
      end
    end
  end

  describe "the list of policies" do
    def listed(page) = page.all("main li h2 a").map { |link| [ link.text, link[:href] ] }

    def conduct = [ PolicyDocument.find("code_of_conduct").title, "/code-of-conduct" ]

    def privacy = [ title, "/privacy" ]

    it "leads a visitor to every policy, with the code of conduct only while it is on" do
      ask_for_agreement
      on = open_page("/policies")
      ask_for_agreement(required: false)
      off = open_page("/policies")

      expect([ listed(on), listed(off) ]).to eq([ [ conduct, privacy ], [ privacy ] ])
      expect(off).to have_css("h1", exact_text: I18n.t("policy_documents.list.title"), count: 1)
      expect(off).to have_title(I18n.t("policy_documents.list.title"), exact: true)
    end

    it "gives a published policy's date and its versions, and neither for the standard wording" do
      ask_for_agreement
      publish(1)
      version = publish(2)

      conduct, privacy = open_page("/policies").all("main li").to_a

      expect(privacy).to have_css("time[datetime='#{version.published_at.to_date.iso8601}']")
      expect(privacy).to have_link("#{I18n.t("policy_documents.version.all")}: #{title}", href: policy_versions_path("privacy"), exact: true)
      expect(conduct).to have_no_css("time")
      expect(conduct.all("a").size).to eq(1)
    end

    it "leaves the published words in the database" do
      publish(1)
      reads = []

      ActiveSupport::Notifications.subscribed(->(event) { reads << event.payload[:sql] }, "sql.active_record") { get "/policies" }

      expect(reads.grep(/FROM "policy_versions"/)).to be_present
      expect(reads.grep(/"sections"|SELECT "policy_versions"\.\*/)).to be_empty
    end

    it "opens for someone who still has to agree, and leads to where they can" do
      ask_for_agreement
      sign_in(create(:user))

      page = open_page("/policies")

      expect(response).to have_http_status(:ok)
      expect(page.find("main")).to have_link(I18n.t("policy_documents.agreement.read"), href: code_of_conduct_path, exact: true)
    end

    it "leaves /policies to an app that draws its own" do
      names = Rails.application.routes.routes.map(&:name)

      expect(names.index("root")).to be < names.index("all_policies")
    end
  end

  describe "its published versions" do
    it "are listed and read as the code of conduct's are, though nobody is asked to agree" do
      ask_for_agreement(required: false)
      first = publish(1)
      publish(2)

      list = open_page("/policies/privacy/versions")
      earlier = open_page("/policies/privacy/versions/1")

      expect(list).to have_css("h1", exact_text: title)
      expect(list.all("ol > li a").map { it[:href] }).to eq([ policy_version_path("privacy", 2), policy_version_path("privacy", first) ])
      expect(earlier).to have_css("[role=note]", text: I18n.t("policy_documents.version.superseded"))
      expect(earlier).to have_text("Words 1")
    end
  end
end
