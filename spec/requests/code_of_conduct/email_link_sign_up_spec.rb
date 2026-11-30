require "rails_helper"

RSpec.describe "Code of conduct on email-link sign-up", type: :request do
  let(:token) { MagicLinkToken.create_for_email("conduct-signup@example.com") }
  let(:registrant) { User.find_by(email_address: "conduct-signup@example.com") }

  before { allow(Rails.configuration.x.signup).to receive(:mode).and_return(:open) }

  def register(**fields)
    post magic_link_callback_path(token: token), params: { user: { first_name: "Jane", last_name: "Doe", **fields } }
  end

  context "with the switch off" do
    it "shows no tick box" do
      get magic_link_callback_path(token: token)

      expect(response.body).not_to include(I18n.t("code_of_conducts.agreement.label"))
    end

    it "creates the account without recording an agreement" do
      register

      expect(registrant.code_of_conduct_acceptances).to be_empty
    end
  end

  context "with the switch on" do
    before { enable_code_of_conduct }

    it "shows the tick box and a link to the code that says it opens a new tab" do
      get magic_link_callback_path(token: token)

      page = Nokogiri::HTML(response.body)
      expect(page.at_css("input[type=checkbox][name='user[code_of_conduct]'][aria-required=true]")).to be_present
      link = page.at_css("a[href='#{code_of_conduct_path}'][target=_blank]")
      expect(link.text.squish).to eq(I18n.t("code_of_conducts.agreement.link"))
    end

    it "records the agreement with the account" do
      register(code_of_conduct: "1")

      expect(response).to redirect_to(root_path)
      expect(registrant.code_of_conduct_acceptances.pluck(:version, :workspace_id)).to eq([ [ CodeOfConduct::VERSION, nil ] ])
      expect(registrant).not_to be_awaiting_completion
    end

    it "refuses an unticked box, telling them what to do, and keeps the token" do
      expect { register(code_of_conduct: "0") }.not_to change(User, :count)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.body).to include(CGI.escapeHTML(I18n.t("activerecord.errors.models.user.attributes.code_of_conduct.accepted")))
      expect(MagicLinkToken.find_by(token_digest: MagicLinkToken.digest(token)).consumed_at).to be_nil
    end

    it "treats a missing tick box as unticked" do
      expect { register }.not_to change(User, :count)

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end
end
