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

  # The app's whole list of routes, as if its own file held only these.
  def routes_with_own(routes)
    Dir.mktmpdir do |folder|
      File.write(File.join(folder, "app.rb"), routes)
      drawn = ActionDispatch::Routing::RouteSet.new.tap { it.draw_paths = [ Pathname(folder) ] }
      allow(Rails.application).to receive(:routes).and_return(drawn)
      # A mounted engine would take its address from these routes for the rest of the run.
      allow_any_instance_of(ActionDispatch::Routing::Mapper).to receive(:mount)
      load Rails.root.join("config/routes.rb")
      drawn
    end
  end

  describe "the privacy page" do
    it "is at /privacy" do
      expect(privacy_policy_path).to eq("/privacy")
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
      expect(page.find("main")).to have_link(I18n.t("policy_documents.agreement.read"), href: policy_agreement_path, exact: true)
      expect(page.find("main")).to have_no_button
      expect(page).to have_no_button(I18n.t("navigation.sign_out"), exact: true)
    end

    it "has no such link for someone who agreed, who keeps the app's navigation" do
      ask_for_agreement
      sign_in(create(:user, code_of_conduct_accepted_at: Time.current))

      page = open_page("/privacy")

      expect(page.find("main")).to have_no_link(href: policy_agreement_path)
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
        answers = -> { %w[/privacy /cookies /code-of-conduct].map { |path| get("#{path}.#{format}") } }

        as_visitor = answers.call
        sign_in(create(:user))
        as_member = answers.call

        expect([ as_visitor, as_member ]).to all(satisfy { |answer| answer.uniq.one? && answer.first >= 400 })
      end
    end
  end

  describe "the cookies page" do
    def table_rows(page)
      page.find("main table").all("tbody tr").map { |row| row.all("th, td").map(&:text) }
    end

    def words_shown(page) = page.all("main .lexxy-content p").map(&:text)

    def words_either_way
      %w[about.body browser.drafts browser.help_pages players.body choices.browser].map { cookie_words(it) }
    end

    { "a visitor" => false, "a member" => true }.each do |reader, signed_in|
      it "shows #{reader} its words and every cookie the app sets" do
        show_template_sections
        list_only_necessary_cookies
        sign_in(create(:user)) if signed_in

        page = open_page("/cookies")

        expect(response).to have_http_status(:ok)
        expect(page).to have_title(cookie_words("title"), exact: true)
        expect(page).to have_css("h1", exact_text: cookie_words("title"), count: 1)
        expect(page.all("main h2").map(&:text)).to eq(%w[about list browser players choices].map { cookie_words("#{it}.heading") })
        expect(table_rows(page)).to eq(CookieList.rows.map(&:values)).and(be_present)
        expect(words_shown(page)).to match_array(words_either_way + [ cookie_words("list.only_needed") ])
      end
    end

    it "says how to refuse a cookie and change your mind, once there is one to refuse" do
      show_template_sections
      list_optional_cookie

      page = open_page("/cookies")

      expect(table_rows(page).map(&:first)).to include("visits", Biscuit.configuration.cookie_name)
      expect(words_shown(page)).to match_array(words_either_way + %w[list.optional choices.change].map { cookie_words(it) })
      expect(page.find("footer")).to have_button(I18n.t("footer.cookie_settings"), exact: true)
    end

    it "opens for someone who still has to agree to the code of conduct, and asks nothing itself" do
      ask_for_agreement
      sign_in(create(:user))

      page = open_page("/cookies")

      expect(response).to have_http_status(:ok)
      expect(page.find("main")).to have_link(I18n.t("policy_documents.agreement.read"), href: policy_agreement_path, exact: true)
      expect(page.find("main")).to have_no_button
    end

    {
      "without a name" => 'get "cookies", to: "pages#show", id: "about"',
      "named cookies" => 'get "cookies", to: "pages#show", id: "about", as: :cookies',
      "beside one at /cookie-policy" => %(get "cookies", to: "pages#show", id: "about"\nget "cookie-policy", to: "pages#show", id: "about"),
      "beside one at /cookie_policy" => %(get "cookies", to: "pages#show", id: "about"\nget "cookie_policy", to: "pages#show", id: "about")
    }.each do |kind, own|
      it "leaves /cookies to an app's own page #{kind}" do
        routes = routes_with_own(own)

        answer = routes.recognize_path("/cookies")

        expect(answer).to include(controller: "pages")
      end
    end

    it "is at /cookies in an app without such a page" do
      routes = routes_with_own("")

      answer = routes.recognize_path("/cookies")

      expect(answer).to include(controller: "policies", key: "cookies")
    end
  end

  describe "the content policy" do
    def add_hidden_content_policy = add_content_policy(hidden_until_published: true)

    def content_title = PolicyDocument.find("content").title

    def read_as(reader)
      sign_in(create(:user)) if reader == "a member"
      sign_in_new_operator if reader == "an operator"
    end

    [ "a visitor", "a member", "an operator" ].each do |reader|
      it "is nowhere to be found by #{reader} until it is published" do
        add_hidden_content_policy
        read_as(reader)

        answers = %w[/content-policy /policies/content/versions /policies/content/versions/1].map { |path| get(path) }
        list = open_page("/policies")

        expect(answers).to all(eq(404))
        expect(list).to have_link(title, href: "/privacy").and have_css("footer a")
        expect(list).to have_no_text(content_title)
        expect(list).to have_no_link(href: %r{/content-policy|/policies/content})
      end

      it "is read by #{reader} once it is published, with its history" do
        add_hidden_content_policy
        read_as(reader)
        version = publish(1, policy: "content")

        page = open_page("/content-policy")

        expect(response).to have_http_status(:ok)
        expect(page).to have_title(content_title, exact: true)
        expect(page.find("main")).to have_css("h1", exact_text: content_title, count: 1).and have_css("p", exact_text: "Words 1")
        expect(page.find("main")).to have_css("time[datetime='#{version.published_at.to_date.iso8601}']")
        expect(page.find("main")).to have_link(I18n.t("policy_documents.version.all"), href: policy_versions_path("content"), exact: true)
      end
    end

    it "is in the list of policies once it is published, with its date and its versions" do
      add_hidden_content_policy
      publish(1, policy: "content")

      listed = open_page("/policies").find("main li", text: content_title)

      expect(listed).to have_link(content_title, href: "/content-policy", exact: true).and have_css("time")
      expect(listed).to have_link("#{I18n.t("policy_documents.version.all")}: #{content_title}", href: policy_versions_path("content"), exact: true)
    end

    it "leaves /content-policy to an app's own page" do
      own = routes_with_own('get "content-policy", to: "pages#show", id: "about", as: :content_policy')
      template = routes_with_own("")

      answers = [ own, template ].map { it.recognize_path("/content-policy") }

      expect(answers).to match([ a_hash_including(controller: "pages"), a_hash_including(controller: "policies", key: "content") ])
    end
  end

  describe "the list of policies" do
    def listed(page) = page.all("main li h2 a").map { |link| [ link.text, link[:href] ] }

    def conduct = [ PolicyDocument.find("code_of_conduct").title, "/code-of-conduct" ]

    def privacy = [ title, "/privacy" ]

    def cookie_list = [ PolicyDocument.find("cookies").title, "/cookies" ]

    it "leads a visitor to every policy, with the code of conduct only while it is on" do
      ask_for_agreement
      on = open_page("/policies")
      ask_for_agreement(required: false)
      off = open_page("/policies")

      expect([ listed(on), listed(off) ]).to eq([ [ conduct, privacy, cookie_list ], [ privacy, cookie_list ] ])
      expect(off).to have_css("h1", exact_text: I18n.t("policy_documents.list.title"), count: 1)
      expect(off).to have_title(I18n.t("policy_documents.list.title"), exact: true)
    end

    it "gives a published policy's date and its versions, and neither for the standard wording" do
      ask_for_agreement
      publish(1)
      version = publish(2)

      conduct, privacy, cookies = open_page("/policies").all("main li").to_a

      expect(privacy).to have_css("time[datetime='#{version.published_at.to_date.iso8601}']")
      expect(privacy).to have_link("#{I18n.t("policy_documents.version.all")}: #{title}", href: policy_versions_path("privacy"), exact: true)
      expect([ conduct, cookies ]).to all(have_no_css("time").and(have_link(count: 1)))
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
      expect(page.find("main")).to have_link(I18n.t("policy_documents.agreement.read"), href: policy_agreement_path, exact: true)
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
