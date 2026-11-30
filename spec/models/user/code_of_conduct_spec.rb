require "rails_helper"

RSpec.describe User, "code of conduct" do
  it "has not accepted before agreeing" do
    member = create(:user)

    expect(member.accepted_code_of_conduct?).to be(false)
  end

  it "records the current version" do
    member = create(:user)

    member.accept_code_of_conduct!(version: CodeOfConduct::VERSION)

    expect(member.accepted_code_of_conduct?).to be(true)
    expect(member.code_of_conduct_acceptances.pluck(:version)).to eq([ CodeOfConduct::VERSION ])
  end

  it "has not accepted new words after agreeing to older ones" do
    member = create(:user)
    member.accept_code_of_conduct!(version: CodeOfConduct::VERSION)

    change_code_of_conduct_version("2099-01-01.1")

    expect(member.accepted_code_of_conduct?).to be(false)
  end

  it "refuses to record words that are no longer current" do
    member = create(:user)

    expect { member.accept_code_of_conduct!(version: "1999-01-01.1") }.to raise_error(CodeOfConduct::StaleVersion)
    expect(member.code_of_conduct_acceptances).to be_empty
  end

  it "records a version once, however often it is accepted" do
    member = create(:user)

    2.times { member.accept_code_of_conduct!(version: CodeOfConduct::VERSION) }

    expect(member.code_of_conduct_acceptances.count).to eq(1)
  end
end
