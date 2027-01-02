# Which policies someone still has to agree to, and when they agreed to each.
module AgreesToPolicies
  extend ActiveSupport::Concern

  # Every policy in config/policies.yml with `agreement: true` needs a date of its own here.
  AGREED_AT = { "code_of_conduct" => :code_of_conduct_accepted_at, "content" => :content_policy_accepted_at }.freeze

  class_methods do
    # By key, the newest version of each policy that asks people to agree now: nil for one that asks
    # while nothing is published.
    def policies_asking
      documents = agreeable_policies
      return {} if documents.empty?

      newest = PolicyVersion.newest_by_policy(documents.map(&:key))
      asking = documents.select { |document| newest[document.key]&.agreement_since || document.asks_before_publishing? }
      asking.to_h { |document| [ document.key, newest[document.key] ] }
    end

    def agreeable_policies
      documents = PolicyDocument.all.select { |document| document.asks_for_agreement? && document.available? }
      documents.each do |document|
        AGREED_AT.fetch(document.key) do |key|
          raise ArgumentError, "#{key} asks for agreement, but AgreesToPolicies::AGREED_AT names no date for it"
        end
      end
    end

    # to_date takes the date quoted or not, since YAML reads an unquoted one as a Date.
    def code_of_conduct_revised_on
      I18n.t("code_of_conduct.revised_on").to_date
    end
  end

  def policies_owed(asking = self.class.policies_asking)
    asking.filter_map { |key, version| key if owes?(key, version) }
  end

  # Takes { "code_of_conduct" => 2 }, where 0 is the standard wording. False, with nothing saved, unless every number is current.
  # The uncached read takes the write lock, so no version can come out between it and the save.
  def agree_to!(numbers)
    numbers = numbers.slice(*self.class.agreeable_policies.map(&:key))
    return false if numbers.empty?

    transaction do
      newest = PolicyVersion.uncached { PolicyVersion.newest_by_policy(numbers.keys) }
      next false unless numbers.all? { |key, number| number == newest[key]&.number.to_i }

      now = Time.current
      owed = numbers.keys.select { |key| owes?(key, newest[key]) }
      update!(owed.to_h { |key| [ AGREED_AT.fetch(key), now ] })
    end
  end

  # While nothing is published, the date in config/locales/en/code_of_conduct.en.yml decides, by the day.
  # A date still ahead asks nobody who has agreed until it comes.
  def accepted_code_of_conduct?
    return false unless code_of_conduct_accepted_at

    newest = PolicyVersion.newest_by_policy(%w[code_of_conduct])
    !owes?("code_of_conduct", newest["code_of_conduct"])
  end

  # False, with nothing saved, when version_number isn't the current one; 0 is the standard wording.
  # The uncached read takes the write lock, so no version can come out between it and the save.
  def accept_code_of_conduct!(version_number: nil)
    transaction do
      current = PolicyVersion.uncached { PolicyVersion.of("code_of_conduct").maximum(:number) }.to_i
      next false if version_number && version_number != current

      update!(code_of_conduct_accepted_at: Time.current)
    end
  end

  private

  def owes?(key, version)
    agreed_at = public_send(AGREED_AT.fetch(key))
    since = version&.agreement_since
    return agreed_at.nil? || agreed_at < since if since

    key == "code_of_conduct" && !(agreed_at && accepted_standard_code_of_conduct?)
  end

  def accepted_standard_code_of_conduct?
    revised_on = self.class.code_of_conduct_revised_on
    revised_on.future? || code_of_conduct_accepted_at.to_date >= revised_on
  end
end
