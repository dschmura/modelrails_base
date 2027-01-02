require "rails_helper"

RSpec.describe "Agreeing to every policy someone owes", type: :request do
  def publish(policy, number: 1, words: "#{policy} #{number}", **attributes)
    html = "<h3>In short</h3><p>#{words}</p>"
    section = { "key" => "about", "heading" => "About", "choice" => "own", "included" => true, "source" => html, "html" => html }
    create(:policy_version, policy: policy, number: number, sections: [ section ], **attributes)
  end

  def both_asked
    conduct_required
    add_content_policy
    publish("code_of_conduct", published_at: 1.hour.ago)
    publish("content", published_at: 1.hour.ago)
  end

  def sign_in_someone(**attributes) = create(:user, **attributes).tap { |member| sign_in(member) }

  def read_page_to_agree(path = policy_agreement_path)
    get path
    Capybara.string(response.body)
  end

  def titles(*policies) = policies.map { |policy| PolicyDocument.find(policy).title }

  def several = I18n.t("policy_agreements.show.several", count: 2)

  describe "the page" do
    it "is at /policies/agreement, drawn before an app's own routes" do
      names = Rails.application.routes.routes.map(&:name)

      expect(policy_agreement_path).to eq("/policies/agreement")
      expect(names.index("policy_agreement")).to be < names.index("root")
    end

    it "sends a visitor to sign in, and back here afterwards" do
      both_asked

      get policy_agreement_path

      expect(response).to redirect_to(new_session_path)
      expect(session[:return_to_after_authenticating]).to eq(policy_agreement_path)
    end

    it "shows the words of every policy owed, in full, one heading level at a time" do
      both_asked
      sign_in_someone

      page = read_page_to_agree

      conduct, content = titles("code_of_conduct", "content")
      headings = page.find("main").all("h1, h2, h3, h4, h5, h6").map { |heading| [ heading.tag_name, heading.text ] }
      expect(headings).to eq([
        [ "h1", I18n.t("policy_agreements.show.title") ],
        [ "h2", conduct ], [ "h3", "About" ], [ "h4", "In short" ],
        [ "h2", content ], [ "h3", "About" ], [ "h4", "In short" ]
      ])
      expect(page).to have_css("p", exact_text: "code_of_conduct 1").and have_css("p", exact_text: "content 1")
      expect(page).to have_title(I18n.t("policy_agreements.show.title"), exact: true)
      expect(page).to have_text(several)
    end

    it "shows only the policy that is owed" do
      both_asked
      sign_in_someone(code_of_conduct_accepted_at: Time.current)

      page = read_page_to_agree

      expect(page.all("main h2").map(&:text)).to eq(titles("content"))
      expect(page).to have_no_text(several)
    end

    it "shows the standard code of conduct while none is published" do
      conduct_required
      sign_in_someone

      page = read_page_to_agree

      expect(page.all("main h3").map(&:text)).to eq(PolicyDocument.find("code_of_conduct").sections.map(&:heading))
    end

    it "leads to the published versions of each, named for its policy" do
      both_asked
      sign_in_someone

      page = read_page_to_agree

      %w[code_of_conduct content].each do |policy|
        name = "#{I18n.t("policy_documents.version.all")}: #{PolicyDocument.find(policy).title}"
        expect(page.find("main")).to have_link(name, href: policy_versions_path(PolicyDocument.find(policy)), exact: true)
      end
    end

    it "leaves out the app's navigation, since none of it would work" do
      both_asked
      sign_in_someone

      expect(read_page_to_agree).to have_no_button(I18n.t("navigation.sign_out"), exact: true)
    end

    it "sends someone who owes nothing on" do
      both_asked
      sign_in_someone(code_of_conduct_accepted_at: Time.current, content_policy_accepted_at: Time.current)

      get policy_agreement_path

      expect(response).to redirect_to(root_path)
    end

    it "opens for someone who hasn't finished onboarding" do
      both_asked
      allow(TenancyConfig).to receive(:none?).and_return(true)
      sign_in_someone(onboarded_at: nil)

      get policy_agreement_path

      expect(response).to have_http_status(:ok)
    end
  end
end
