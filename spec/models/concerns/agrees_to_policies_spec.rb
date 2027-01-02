require "rails_helper"

RSpec.describe User do
  def publish_content(number: 1, **attributes) = create(:policy_version, policy: "content", number: number, **attributes)

  def member_who_agreed(conduct: nil, content: nil)
    create(:user, code_of_conduct_accepted_at: conduct, content_policy_accepted_at: content)
  end

  def now = Time.current.change(usec: 0)

  def publish_edit(policy, agreement)
    edit = PolicyEdit.start(PolicyDocument.find(policy))
    edit.assign_attributes(agreement: agreement, note: "Clearer words")
    edit.publish(by: create(:user)) || raise(edit.errors.full_messages.to_sentence)
  end

  describe "#policies_owed" do
    it "lists what someone who never agreed owes, in the order of the list of policies" do
      conduct_required
      add_content_policy
      publish_content

      owed = create(:user).policies_owed

      expect(owed).to eq(%w[code_of_conduct content])
    end

    it "leaves the code of conduct out while it is off" do
      conduct_required(false)
      add_content_policy
      publish_content

      owed = create(:user).policies_owed

      expect(owed).to eq(%w[content])
    end

    it "holds nobody to a policy nothing is published of, except the code of conduct" do
      conduct_required
      add_content_policy

      owed = create(:user).policies_owed

      expect(owed).to eq(%w[code_of_conduct])
    end

    it "holds nobody to a policy whose published version asks nobody" do
      add_content_policy
      publish_content(agreement_since: nil)

      owed = create(:user).policies_owed

      expect(owed).to be_empty
    end

    it "takes no notice of a published policy the app no longer describes, or one that doesn't ask" do
      allow(PolicyDocument).to receive(:all).and_wrap_original { |all| all.call.reject { it.key == "content" } }
      publish_content
      create(:policy_version, policy: "privacy")

      owed = create(:user).policies_owed

      expect(owed).to be_empty
    end

    it "compares each policy's own date to the moment its agreement counts from" do
      freeze_time
      conduct_required
      add_content_policy
      create(:policy_version, published_at: now - 1.hour)
      publish_content(published_at: now)

      expect(member_who_agreed(conduct: now, content: now).policies_owed).to be_empty
      expect(member_who_agreed(conduct: now, content: now - 1.second).policies_owed).to eq(%w[content])
      expect(member_who_agreed(conduct: now - 2.hours, content: now).policies_owed).to eq(%w[code_of_conduct])
    end

    it "asks only those who still owed it after a later version that asks nobody" do
      add_content_policy
      publish_content(published_at: now - 2.hours, sections: [])
      agreed = member_who_agreed(content: now - 1.hour)
      never_agreed = create(:user)

      publish_edit("content", "nobody")

      expect([ agreed, never_agreed ].map(&:policies_owed)).to eq([ [], %w[content] ])
    end

    it "asks once of the published versions, however many policies there are" do
      conduct_required
      add_content_policy
      create(:policy_version)
      publish_content
      member = member_who_agreed(conduct: now + 1.hour)

      owed = nil
      queries = count_queries_touching("policy_versions") { owed = member.policies_owed }

      expect(owed).to eq(%w[content])
      expect(queries).to eq(1)
    end

    it "says what is missing when a policy asks for agreement and nobody has a date for it" do
      described = { "title" => "privacy_policy.title", "agreement" => true, "sections" => {} }
      allow(PolicyDocument).to receive(:all).and_return([ PolicyDocument.new("house_rules", described) ])
      member = create(:user)

      expect { member.policies_owed }.to raise_error(ArgumentError, /house_rules.*AGREED_AT/)
    end
  end

  describe "#agree_to!" do
    it "records each policy's own date" do
      freeze_time
      conduct_required
      add_content_policy
      publish_content
      member = create(:user)

      recorded = member.agree_to!("code_of_conduct" => 0, "content" => 1)

      expect(recorded).to be(true)
      expect(dates_agreed_by(member)).to eq([ Time.current, Time.current ])
    end

    it "leaves another policy owed" do
      conduct_required
      add_content_policy
      publish_content
      member = create(:user)

      member.agree_to!("code_of_conduct" => 0)

      expect(member.reload.policies_owed).to eq(%w[content])
    end

    it "records nothing when any of the numbers isn't the current one" do
      conduct_required
      add_content_policy
      publish_content(number: 1)
      publish_content(number: 2)
      member = create(:user)

      answers = [ 1, 3, nil, "2" ].map { |number| member.agree_to!("code_of_conduct" => 0, "content" => number) }

      expect(answers).to all(be(false))
      expect(dates_agreed_by(member)).to eq([ nil, nil ])
    end

    it "keeps the date of a policy that wasn't owed" do
      conduct_required
      add_content_policy
      publish_content(published_at: now)
      agreed_at = now - 1.day
      allow(described_class).to receive(:code_of_conduct_revised_on).and_return(agreed_at.to_date)
      member = member_who_agreed(conduct: agreed_at)

      recorded = member.agree_to!("code_of_conduct" => 0, "content" => 1)

      expect(recorded).to be(true)
      expect(dates_agreed_by(member)).to match([ agreed_at, be_within(1.minute).of(Time.current) ])
    end

    it "takes no notice of a policy that asks for no agreement, or that doesn't exist" do
      conduct_required
      member = create(:user)

      recorded = member.agree_to!("code_of_conduct" => 0, "privacy" => 7, "made_up" => 7)

      expect(recorded).to be(true)
      expect(member.reload.policies_owed).to be_empty
    end

    it "records nothing for the code of conduct while it is off" do
      conduct_required(false)
      add_content_policy
      publish_content
      member = create(:user)

      answers = [ { "code_of_conduct" => 0 }, { "code_of_conduct" => 0, "content" => 1 } ].map { member.agree_to!(it) }

      expect(answers).to eq([ false, true ])
      expect(dates_agreed_by(member)).to match([ nil, be_present ])
    end

    it "answers false when nothing was agreed to" do
      conduct_required
      member = create(:user)

      answers = [ member.agree_to!({}), member.agree_to!("privacy" => 0) ]

      expect(answers).to eq([ false, false ])
      expect(dates_agreed_by(member)).to eq([ nil, nil ])
    end

    it "reads the current numbers from the database each time, past the copy a request keeps" do
      conduct_required
      member = create(:user)

      reads = PolicyVersion.cache do
        count_queries_touching("policy_versions") { 2.times { member.agree_to!("code_of_conduct" => 1) } }
      end

      expect(reads).to eq(2)
    end

    it "takes the time only after the read that may have waited" do
      freeze_time
      conduct_required
      member = create(:user)
      allow(PolicyVersion).to receive(:uncached).and_wrap_original do |original, &read|
        original.call(&read).tap { travel 1.minute }
      end

      member.agree_to!("code_of_conduct" => 0)

      expect(member.code_of_conduct_accepted_at).to eq(Time.current)
    end
  end

  describe "#accept_code_of_conduct!" do
    it "records an agreement when the caller names no version" do
      member = create(:user)
      create(:policy_version, number: 1)

      recorded = member.accept_code_of_conduct!

      expect(recorded).to be(true)
      expect(member.reload).to be_accepted_code_of_conduct
    end

    it "records nothing for a version that isn't current, the standard words included" do
      member = create(:user)
      create(:policy_version, number: 1)
      create(:policy_version, number: 2)

      answers = [ 0, 1 ].map { |number| member.accept_code_of_conduct!(version_number: number) }

      expect(answers).to eq([ false, false ])
      expect(member.reload).not_to be_accepted_code_of_conduct
    end

    it "reads the current version from the database each time, past the copy a request keeps" do
      member = create(:user)

      reads = PolicyVersion.cache do
        count_queries_touching("policy_versions") { 2.times { member.accept_code_of_conduct!(version_number: 1) } }
      end

      expect(reads).to eq(2)
    end

    it "takes the time only after the read that may have waited" do
      freeze_time
      member = create(:user)
      allow(PolicyVersion).to receive(:uncached).and_wrap_original do |original, &read|
        original.call(&read).tap { travel 1.minute }
      end

      member.accept_code_of_conduct!(version_number: 0)

      expect(member.code_of_conduct_accepted_at).to eq(Time.current)
    end
  end
end
