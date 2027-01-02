require "rails_helper"

RSpec.describe "Cookie consent banner", type: :request do
  def save_consent
    cookies[Biscuit.configuration.cookie_name] =
      Biscuit::Consent.build_value(analytics: true, marketing: false, preferences: true).to_json
  end

  def saved_consent = cookies[Biscuit.configuration.cookie_name]

  describe "where it shows" do
    def consent_controls
      html = Capybara.string(response.body)
      {
        banner: html.has_css?("[data-controller~='biscuit']", visible: :all),
        dialog: html.has_css?("[role='dialog'][aria-label='#{I18n.t("biscuit.banner.aria_label")}']", visible: :all),
        settings: html.find("footer").has_button?(I18n.t("footer.cookie_settings"))
      }
    end

    { "an app page" => "/session/new", "a docs page" => "/docs" }.each do |kind, path|
      it "is nowhere on #{kind} for a visitor while there is nothing to refuse" do
        list_only_necessary_cookies

        get path

        expect(consent_controls).to eq(banner: false, dialog: false, settings: false)
      end

      it "is on #{kind} for a visitor once there is a cookie to refuse" do
        list_optional_cookie

        get path

        expect(consent_controls).to eq(banner: true, dialog: true, settings: true)
      end
    end

    { "an app page" => "/settings/sessions", "a docs page" => "/docs" }.each do |kind, path|
      it "is nowhere on #{kind} for someone signed in while there is nothing to refuse" do
        list_only_necessary_cookies
        sign_in(create(:user))

        get path

        expect(consent_controls).to eq(banner: false, dialog: false, settings: false)
      end

      it "is on #{kind} for someone signed in once there is a cookie to refuse" do
        list_optional_cookie
        sign_in(create(:user))

        get path

        expect(consent_controls).to eq(banner: true, dialog: true, settings: true)
      end
    end
  end

  describe "an answer saved earlier" do
    { "an app page" => "/session/new", "a docs page" => "/docs" }.each do |kind, path|
      it "is deleted by #{kind} while there is nothing to refuse" do
        list_only_necessary_cookies
        save_consent

        get path

        expect(saved_consent).to be_blank
      end

      it "is kept by #{kind} while there is a cookie to refuse" do
        list_optional_cookie
        save_consent
        answer = saved_consent

        get path

        expect(saved_consent).to eq(answer)
      end
    end

    it "is deleted from the domain the app shares it on, when a page still open sends one" do
      list_only_necessary_cookies
      allow(Biscuit.configuration).to receive(:cookie_domain).and_return("example.com")
      post "/biscuit/consent", params: { categories: { analytics: true } }, as: :json
      expect(saved_consent).to be_present

      get "/session/new"

      expect(saved_consent).to be_blank
    end
  end

  describe "first visit (no consent given)" do
    it "emphasizes Reject non-essential as primary and Accept all as secondary" do
      list_optional_cookie

      get new_session_path

      doc = Nokogiri::HTML(response.body)
      reject_button = doc.at_css("button[data-action='click->biscuit#rejectAll']")
      accept_button = doc.at_css("button[data-action='click->biscuit#acceptAll']")

      expect(reject_button).to be_present
      expect(accept_button).to be_present
      expect(reject_button.text).to include(I18n.t("cookie_consent.reject_non_essential"))
      expect(accept_button.text).to include(I18n.t("biscuit.banner.accept_all"))

      # Reject is the emphasized primary; Accept is the quiet secondary —
      # rejecting must be at least as easy as accepting (GDPR/ePrivacy), and
      # emphasizing Accept is a documented dark pattern.
      expect(reject_button["class"]).to include("biscuit-btn--primary")
      expect(accept_button["class"]).to include("biscuit-btn--secondary")
    end

    it "leads to the page about cookies, which opens" do
      list_optional_cookie

      get new_session_path
      learn_more = Capybara.string(response.body).find_link(I18n.t("biscuit.banner.learn_more"), exact: true)
      get learn_more[:href]

      expect(learn_more[:href]).to eq(cookie_policy_path)
      expect(response).to have_http_status(:ok)
    end

    it "leaves non-essential category checkboxes unchecked (affirmative consent)" do
      list_optional_cookie

      get new_session_path

      checkboxes = Nokogiri::HTML(response.body).css("input[data-biscuit-target='categoryCheckbox']")
      expect(checkboxes).not_to be_empty
      checkboxes.each { |checkbox| expect(checkbox["checked"]).to be_nil }
    end

    it "still offers the manage-preferences toggle for granular consent" do
      list_optional_cookie

      get new_session_path
      toggle_button = Nokogiri::HTML(response.body).at_css("button[data-action='click->biscuit#togglePreferences']")
      expect(toggle_button).to be_present
    end
  end

  describe "manage mode (reopened after consent was already given)" do
    it "drops the accept/reject/manage shortcuts, showing only checkboxes + Save" do
      list_optional_cookie
      save_consent

      get new_session_path

      doc = Nokogiri::HTML(response.body)

      expect(doc.at_css("button[data-action='click->biscuit#acceptAll']")).to be_nil
      expect(doc.at_css("button[data-action='click->biscuit#rejectAll']")).to be_nil
      expect(doc.at_css("button[data-action='click->biscuit#togglePreferences']")).to be_nil
      expect(doc.at_css("button[data-action='click->biscuit#savePreferences']")).to be_present
      expect(response.body).to include(I18n.t("cookie_consent.manage_message"))
    end

    it "pre-fills the category checkboxes from the saved consent" do
      list_optional_cookie
      save_consent

      get new_session_path

      doc = Nokogiri::HTML(response.body)

      expect(doc.at_css("input[data-category='analytics']")["checked"]).to eq("checked")
      expect(doc.at_css("input[data-category='marketing']")["checked"]).to be_nil
      expect(doc.at_css("input[data-category='preferences']")["checked"]).to eq("checked")
    end

    it "server-renders the banner hidden via the hidden attribute (no flash), not CSS" do
      list_optional_cookie
      save_consent

      get new_session_path

      banner = Nokogiri::HTML(response.body).at_css("[data-biscuit-target='banner']")
      expect(banner["hidden"]).to eq("hidden")
    end
  end
end
