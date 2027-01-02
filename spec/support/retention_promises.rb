module RetentionPromises
  # Unvalidated, so a spec can also store a time that can't be read.
  def publish_retention(days, before:, at:, **attributes)
    number = PolicyVersion.maximum(:number).to_i + 1
    build(:policy_version, number:, published_at: at, settings: { "deleted_after" => { "days" => days, "before" => before } }, **attributes)
      .tap { it.save!(validate: false) }
  end

  # Each change is [ days, time ]. The first argument is what held before anything was published.
  def publish_retention_changes(first, *changes)
    befores = [ first, *changes.map(&:first) ]
    changes.each_with_index { |(days, at), index| publish_retention(days, before: befores[index], at:) }
  end

  def days_in_words(count) = I18n.t("policy_documents.facts.days", count: count)
end
