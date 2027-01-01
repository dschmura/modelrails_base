require "rails_helper"

RSpec.describe Operations::PolicyVersionPolicy do
  def workspace_owner
    workspace = create(:workspace)
    create(:user).tap { |user| add_member(workspace, user: user, role: :owner) }
  end

  %i[index? show? new? create?].each do |verb|
    it "answers yes to #{verb} for an operator, and no to a workspace owner who isn't one" do
      operator = create(:user, :operator)
      owner = workspace_owner
      version = build(:policy_version)

      expect(described_class.new(operator, version).public_send(verb)).to be(true)
      expect(described_class.new(owner, version).public_send(verb)).to be(false)
    end
  end

  %i[edit? update? destroy?].each do |verb|
    it "answers no to #{verb}, even for an operator" do
      operator = create(:user, :operator)
      owner = workspace_owner
      version = build(:policy_version)

      expect(described_class.new(operator, version).public_send(verb)).to be(false)
      expect(described_class.new(owner, version).public_send(verb)).to be(false)
    end
  end

  it "answers no to someone who isn't signed in" do
    version = build(:policy_version)

    expect(described_class.new(nil, version).create?).to be(false)
  end
end
