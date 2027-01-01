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
end
