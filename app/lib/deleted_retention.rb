# How long deleted documents, projects and workspaces are kept before PurgeDeletedRecordsJob destroys them.
# See /docs/developer/architecture (Deletion).
module DeletedRetention
  SETTING = "DELETED_RETENTION_DAYS"
  DEFAULT_DAYS = 30

  class Unreadable < StandardError; end

  # Nil days is forever. Nil ended_at is the promise in force.
  Promise = Data.define(:days, :ended_at) do
    # The SQL condition for a deletion time this promise no longer protects.
    def over(deleted_at)
      conditions = []
      conditions << deleted_at.lt(days.days.ago) if days
      conditions << deleted_at.gt(ended_at) if ended_at
      conditions.reduce(:or) || deleted_at.in([])
    end

    def forever? = days.nil?

    # The SQL condition for a deletion time this promise covers.
    def covers(deleted_at) = ended_at ? deleted_at.lteq(ended_at) : deleted_at.not_eq(nil)
  end

  # What was deleted up to a time, and after another unless from is nil. Nil days is forever.
  Longer = Data.define(:from, :until, :days)

  Stored = Data.define(:policy, :number, :settings, :published_at) do
    # Any setting counts, so one under a misspelled name is found and can't be read.
    def time? = settings != {}

    def readable? = settings.is_a?(Hash) && settings.keys == %w[deleted_after] && PolicyVersion.deleted_after?(settings["deleted_after"])

    def days = in_days("days")

    def days_before = in_days("before")

    private

    def in_days(name) = settings["deleted_after"][name].then { it unless it == PolicyVersion::FOREVER }
  end
  private_constant :Stored

  module_function

  # Every time people were told, oldest first. A published one counts before the deploy setting.
  def promises(env = ENV)
    versions = stored
    return [ Promise.new(days: deployed_days(env), ended_at: nil) ] if versions.empty?
    return [ Promise.new(days: nil, ended_at: nil) ] unless versions.all?(&:readable?)

    [ nil, *versions, nil ].each_cons(2).flat_map { |version, newer| made_between(version, newer) }
  end

  # The SQL condition for a deletion time that no promise protects any more.
  def due(deleted_at, promises = self.promises)
    return deleted_at.in([]) if promises.empty?

    Arel::Nodes::And.new(promises.map { |promise| promise.over(deleted_at) })
  end

  # The SQL condition for a deletion time that some promise protects for good.
  def kept_forever(deleted_at)
    promises.select(&:forever?).map { |promise| promise.covers(deleted_at) }.reduce(:or) || deleted_at.in([])
  end

  # The time in force. Nil for forever: asked for, or because it can't be read.
  def days(env = ENV) = promises(env).last.days

  # As a version stores it: a number of days or forever. Nil when it can't be read.
  def in_force(env = ENV) = days(env) || (PolicyVersion::FOREVER unless problem(env))

  # The deploy setting, when a published time has replaced it and it says something else.
  def unused_setting(env = ENV)
    setting = env[SETTING].presence
    return if setting.nil? || stored.empty?

    deployed = deployed_days(env) || (PolicyVersion::FOREVER unless deployed_problem(env))
    setting unless deployed && deployed == in_force(env)
  end

  # What earlier promises keep longer than something deleted now, oldest first. One goes once the last thing it kept has gone.
  def kept_longer
    told = promises
    ends = told.filter_map(&:ended_at).uniq.sort
    longest = [ *ends, nil ].map { |time| [ time, longest_of(told.select { it.ended_at.nil? || (time && it.ended_at >= time) }) ] }
    shortened = longest.each_cons(2).filter_map { |(time, days), (_, next_days)| [ time, days ] if days != next_days }
    left = shortened.reject { |time, days| days && time < days.days.ago }

    [ nil, *left.map(&:first) ].zip(left).filter_map { |from, (time, days)| Longer.new(from:, until: time, days:) if time }
  end

  def last_published_at = stored.last&.published_at

  # The first version whose time can't be read, with its policy and number.
  def unreadable_version = stored.find { |version| !version.readable? }

  def problem(env = ENV)
    return deployed_problem(env) if stored.empty?

    unreadable = unreadable_version or return
    "How long deleted things are kept can't be read in version #{unreadable.number} of #{unreadable.policy}, " \
      "so nothing deleted is removed. It holds #{unreadable.settings.inspect}."
  end

  # The newer version's own word for the time before it covers a version that was removed in between.
  def made_between(version, newer)
    days = []
    days << version.days if version
    days << newer.days_before if newer
    days.uniq.map { |kept| Promise.new(days: kept, ended_at: newer&.published_at) }
  end

  def longest_of(promises) = promises.any?(&:forever?) ? nil : promises.map(&:days).max

  # Uncached, so a job's transaction sees what was published since its last look.
  def stored
    columns = Stored.members
    rows = PolicyVersion.uncached { PolicyVersion.order(:published_at, :id).pluck(*columns) }
    rows.map { |row| Stored.new(*row) }.select(&:time?)
  end

  def deployed_days(env)
    setting = env[SETTING].to_s.strip
    return DEFAULT_DAYS if setting.empty?

    setting.to_i if setting.match?(/\A[1-9]\d{0,4}\z/)
  end

  def deployed_problem(env)
    return if deployed_days(env) || env[SETTING].strip == "never"

    "#{SETTING} is #{env[SETTING].inspect}, so nothing deleted is removed. Use a whole number of days, 1 or more, or never."
  end
  private_class_method :made_between, :longest_of, :stored, :deployed_days, :deployed_problem
end
