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

  def signed_in = I18n.t("sessions.create.success")

  def messages_on(page) = page.find("main").all("[role=note]").map { it.text.squish }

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

    it "has one button, which sends the number of each version shown, and a way out" do
      conduct_required
      add_content_policy
      publish("content", number: 1)
      publish("content", number: 2)
      sign_in_someone

      page = read_page_to_agree

      form = page.find_button(I18n.t("policy_agreements.show.agree"), count: 1).ancestor("form")
      numbers = form.all("input[name^=versions]", visible: :all).to_h { |input| [ input[:name], input[:value] ] }
      expect([ form[:action], form[:method] ]).to eq([ "/policies/agreement", "post" ])
      expect(numbers).to eq("versions[code_of_conduct]" => "0", "versions[content]" => "2")
      expect(page).to have_button(I18n.t("policy_agreements.show.sign_out"), exact: true)
    end

    it "says nothing of a change to someone who only opens it" do
      both_asked
      publish("content", number: 2, note: "Added photos")
      sign_in_someone

      page = read_page_to_agree

      expect(page).to have_no_text(I18n.t("policy_documents.agreement.changed"))
      expect(page).to have_no_text("Added photos")
      expect(messages_on(page)).to eq([ signed_in ])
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

  describe "a message that was on its way" do
    it "is shown above the heading, in a group that takes focus and is named by it, and only once" do
      both_asked
      get policy_agreement_path
      sign_in_someone

      page = read_page_to_agree

      group = page.find("main [role=group][tabindex='-1'][autofocus]:has(~ h1)")
      expect(page.find("##{group["aria-labelledby"]}")).to have_text(signed_in, exact: true)
      expect(group["aria-describedby"]).to be_nil
      expect(page).to have_text(signed_in, count: 1)
      expect(messages_on(read_page_to_agree)).to be_empty
    end

    it "arrives with someone who is stopped on the way to another page, and isn't said again after they agree" do
      both_asked
      sign_in_someone
      follow_redirect!

      expect(response).to redirect_to(policy_agreement_path)
      expect(messages_on(read_page_to_agree)).to eq([ signed_in ])

      post policy_agreement_path, params: { versions: { code_of_conduct: 1, content: 1 } }
      expect(flash.to_h).to eq("notice" => I18n.t("policy_agreements.create.agreed"))
    end

    it "goes on with someone who owes nothing here" do
      both_asked
      get policy_agreement_path
      sign_in_someone(code_of_conduct_accepted_at: Time.current, content_policy_accepted_at: Time.current)

      follow_redirect!
      follow_redirect!

      expect(request.path).to eq(root_path)
      expect(flash[:notice]).to eq(signed_in)
    end
  end

  describe "someone who owes an agreement" do
    it "can still read every policy and its published versions" do
      both_asked
      version = publish("privacy")
      sign_in_someone
      documents = %w[code_of_conduct content privacy].map { |policy| PolicyDocument.find(policy) }
      histories = documents.flat_map { |document| [ policy_versions_path(document), policy_version_path(document, version) ] }

      answers = [ code_of_conduct_path, app_content_policy_path, privacy_policy_path, app_cookies_path, *histories ].index_with { |path| get(path) }

      expect(answers.values).to all(eq(200))
    end

    it "can still open the list of policies" do
      conduct_required
      sign_in_someone

      get all_policies_path

      expect(response).to have_http_status(:ok)
    end

    it "can still sign out" do
      both_asked
      sign_in_someone

      delete session_path

      expect(response).to redirect_to(new_session_path)
    end

    it "is refused, not sent here, when asking for something other than a page" do
      both_asked
      sign_in_someone(code_of_conduct_accepted_at: Time.current)

      get edit_settings_profile_path, as: :json

      expect(response).to have_http_status(:forbidden)
    end
  end

  describe "agreeing" do
    def agree_to(**numbers) = post(policy_agreement_path, params: { versions: numbers })

    it "records each policy, and says thanks on the person's usual home" do
      freeze_time
      both_asked
      member = sign_in_someone

      agree_to(code_of_conduct: 1, content: 1)

      expect(dates_agreed_by(member)).to eq([ Time.current, Time.current ])
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq(I18n.t("policy_agreements.create.agreed"))
    end

    it "returns people to where they were going, when that is still known" do
      both_asked
      member = create(:user, password: nil)
      get edit_settings_profile_path
      sign_in(member)

      agree_to(code_of_conduct: 1, content: 1)

      expect(response).to redirect_to(edit_settings_profile_path)
    end

    it "lets them through afterwards" do
      both_asked
      sign_in_someone
      agree_to(code_of_conduct: 1, content: 1)

      get edit_settings_profile_path

      expect(response).to have_http_status(:ok)
    end

    it "takes someone from the page that stops them, past the words, and through, with the code of conduct off" do
      conduct_required(false)
      add_content_policy
      publish("content", published_at: 1.hour.ago)
      member = sign_in_someone

      get edit_settings_profile_path
      expect(response).to redirect_to(policy_agreement_path)

      get app_content_policy_path
      expect(Capybara.string(response.body).find("main")).to have_css("p", exact_text: "content 1")

      form = read_page_to_agree.find_button(I18n.t("policy_agreements.show.agree")).ancestor("form")
      post form[:action], params: form.all("input[name^=versions]", visible: :all).map { |input| "#{input[:name]}=#{input[:value]}" }.join("&")
      expect(member.reload.content_policy_accepted_at).to be_present

      get edit_settings_profile_path
      expect(response).to have_http_status(:ok)
    end

    it "records nothing when one policy changed since the page was opened" do
      both_asked
      member = sign_in_someone
      publish("content", number: 2)

      agree_to(code_of_conduct: 1, content: 1)

      expect(response).to redirect_to(policy_agreement_path)
      expect(response).to have_http_status(:see_other)
      expect(dates_agreed_by(member)).to eq([ nil, nil ])
    end

    it "doesn't count the standard words just after a first version came out" do
      conduct_required
      member = sign_in_someone
      publish("code_of_conduct")

      agree_to(code_of_conduct: 0)

      expect(response).to redirect_to(policy_agreement_path)
      expect(dates_agreed_by(member)).to eq([ nil, nil ])
    end

    it "counts what the page showed when another policy began to ask meanwhile, and asks for that one next" do
      both_asked
      member = sign_in_someone

      agree_to(code_of_conduct: 1)

      expect(member.reload.policies_owed).to eq(%w[content])
    end

    it "takes no notice of a policy agreed to in another tab, though a newer version of it asks nobody" do
      freeze_time
      both_asked
      agreed_at = 1.minute.ago
      member = sign_in_someone(content_policy_accepted_at: agreed_at)
      publish("content", number: 2, agreement_since: 1.hour.ago)

      agree_to(code_of_conduct: 1, content: 1)

      expect(response).to redirect_to(root_path)
      expect(dates_agreed_by(member)).to eq([ Time.current, agreed_at ])
    end

    it "thanks someone who owes nothing any more and leaves their dates, whatever number they send" do
      both_asked
      agreed_at = Time.current.change(usec: 0)
      member = sign_in_someone(code_of_conduct_accepted_at: agreed_at, content_policy_accepted_at: agreed_at)

      agree_to(code_of_conduct: 7, content: 7)

      expect(flash[:notice]).to eq(I18n.t("policy_agreements.create.agreed"))
      expect(dates_agreed_by(member)).to eq([ agreed_at, agreed_at ])
    end

    it "asks a visitor to sign in" do
      both_asked

      agree_to(code_of_conduct: 1, content: 1)

      expect(response).to redirect_to(new_session_path)
    end

    {
      "nothing" => {},
      "words in place of the numbers" => { versions: "all" },
      "a list in place of the numbers" => { versions: [ "1" ] },
      "no numbers" => { versions: { code_of_conduct: "", content: "one" } },
      "only other names" => { versions: { privacy: "1", made_up: "1" } },
      "a list for a number" => { versions: { code_of_conduct: [ "1" ], content: "1" } },
      "more names inside a number" => { versions: { code_of_conduct: { number: "1" }, content: "1" } },
      "numbers and more" => { versions: { code_of_conduct: "1 or 2", content: "1\n2" } },
      "a number longer than a cookie holds" => { versions: { code_of_conduct: "9" * 5000, content: "1" } }
    }.each do |sent, params|
      it "records nothing when it is sent #{sent}" do
        both_asked
        member = sign_in_someone

        post policy_agreement_path, params: params

        expect(response).to redirect_to(policy_agreement_path)
        expect(dates_agreed_by(member)).to eq([ nil, nil ])
      end
    end

    it "takes no word for the standard words" do
      conduct_required
      member = sign_in_someone

      post policy_agreement_path, params: { versions: { code_of_conduct: "standard" } }

      expect(dates_agreed_by(member)).to eq([ nil, nil ])
    end

    def follow_to_message
      follow_redirect!
      Capybara.string(response.body).find("main [role=group][tabindex='-1'][autofocus]")
    end

    def description_of(message)
      Capybara.string(response.body).find("##{message["aria-describedby"]}").all("p").map(&:text)
    end

    it "says the words changed, in a message that takes focus, and names each policy that did with its note" do
      both_asked
      sign_in_someone
      publish("code_of_conduct", number: 2, note: "Clearer words")
      publish("content", number: 2, note: nil)

      agree_to(code_of_conduct: 1, content: 1)

      message = follow_to_message
      label = Capybara.string(response.body).find("##{message["aria-labelledby"]}")
      conduct, content = titles("code_of_conduct", "content")
      expect(Capybara.string(response.body)).to have_css("main [autofocus] ~ h1", count: 1)
      expect(label).to have_text(I18n.t("policy_documents.agreement.changed"), exact: true)
      expect(description_of(message)).to eq([ "#{conduct}: Clearer words", content ])
      expect(Capybara.string(response.body)).to have_css("p", exact_text: "code_of_conduct 2").and have_css("p", exact_text: "content 2")
    end

    it "names only the policy that changed" do
      both_asked
      sign_in_someone
      publish("content", number: 2, note: "Added photos")

      agree_to(code_of_conduct: 1, content: 1)

      expect(description_of(follow_to_message)).to eq([ "#{titles("content").sole}: Added photos" ])
    end

    it "names none when it was sent no numbers" do
      both_asked
      sign_in_someone

      post policy_agreement_path

      expect(follow_to_message["aria-describedby"]).to be_nil
    end
  end
end
