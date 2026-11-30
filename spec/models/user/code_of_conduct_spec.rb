require "rails_helper"

RSpec.describe User, "code of conduct" do
  describe "the tick box at sign-up" do
    let(:user) { build(:user, code_of_conduct: "0") }

    it "is not asked for while the switch is off" do
      expect(user).to be_valid
    end

    it "must be ticked while the switch is on" do
      enable_code_of_conduct

      expect(user).not_to be_valid
      expect(user.errors[:code_of_conduct]).to include(I18n.t("activerecord.errors.models.user.attributes.code_of_conduct.accepted"))
    end

    it "is not asked of an account made without the form" do
      enable_code_of_conduct

      expect(build(:user)).to be_valid
    end
  end

  describe "#accept_code_of_conduct!" do
    it "records the current version, outside any workspace" do
      user = create(:user)

      acceptance = user.accept_code_of_conduct!

      expect(acceptance).to have_attributes(version: CodeOfConduct::VERSION, workspace_id: nil)
    end

    it "records a version only once per account" do
      user = create(:user)
      user.accept_code_of_conduct!

      expect { user.accept_code_of_conduct! }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe "#complete_account" do
    let(:user) { create(:user, first_name: "Robin", last_name: "Provider", awaiting_completion: true) }

    before { enable_code_of_conduct }

    it "saves the names, records the agreement and lets the account in" do
      expect(user.complete_account(first_name: "Robin", last_name: "Quill", code_of_conduct: "1")).to be(true)

      expect(user.reload).to have_attributes(last_name: "Quill", awaiting_completion: false)
      expect(user.code_of_conduct_acceptances.pluck(:version)).to eq([ CodeOfConduct::VERSION ])
    end

    it "refuses an unticked box and keeps the account waiting" do
      expect(user.complete_account(first_name: "Robin", last_name: "Quill", code_of_conduct: "0")).to be(false)

      expect(user).to be_awaiting_completion
      expect(user.reload).to have_attributes(last_name: "Provider", awaiting_completion: true)
      expect(user.code_of_conduct_acceptances).to be_empty
    end

    it "refuses blank names" do
      expect(user.complete_account(first_name: "", last_name: "Quill", code_of_conduct: "1")).to be(false)

      expect(user.errors[:first_name]).to be_present
      expect(user.reload.code_of_conduct_acceptances).to be_empty
    end
  end
end
