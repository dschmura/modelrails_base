require "rails_helper"

RSpec.describe DeletedRetention do
  include RetentionPromises

  def days_for(value) = described_class.days({ "DELETED_RETENTION_DAYS" => value }.compact)

  def problem_with(value) = described_class.problem({ "DELETED_RETENTION_DAYS" => value }.compact)

  def due?(project, at:)
    travel_to(at) { Project.where(described_class.due(Project.arel_table[:discarded_at])).exists?(project.id) }
  end

  # The whole days a thing deleted at that time is kept, neither a second less nor more.
  def days_kept(deleted_at)
    project = create(:project).tap { it.update_columns(discarded_at: deleted_at) }
    return "forever" unless due?(project, at: deleted_at + 200.years)

    (1..100).find { |days| due?(project, at: deleted_at + days.days + 1.second) }
      .tap { |days| expect(due?(project, at: deleted_at + days.days)).to be(false) }
  end

  def remove(number) = PolicyVersion.where(number:).delete_all

  def first_of_march = Time.utc(2027, 3, 1, 12)

  # The smallest step the database stores.
  def one_tick = Rational(1, 1_000_000)

  def second_of_march = Time.utc(2027, 3, 2, 12)

  it "keeps deleted things 30 days unless an app says otherwise" do
    expect([ nil, "", " " ].map { days_for(it) }).to eq([ 30, 30, 30 ])
  end

  it "takes a whole number of days" do
    expect([ "90", " 14 ", "1" ].map { days_for(it) }).to eq([ 90, 14, 1 ])
  end

  it "keeps them forever when told never, which is no problem" do
    expect(days_for("never")).to be_nil
    expect(problem_with("never")).to be_nil
  end

  it "keeps them forever when the setting can't be read, and says so" do
    [ "30d", "0", "-5", "1.5", "0x10", "30\n7", "9" * 20 ].each do |value|
      expect(days_for(value)).to be_nil, value.inspect
      expect(problem_with(value)).to include("DELETED_RETENTION_DAYS", value.inspect)
    end
  end

  it "makes the one promise the deploy setting holds while nothing is published" do
    create(:policy_version, settings: {})

    promises = [ nil, "90", "never", "30d" ].map { described_class.promises({ "DELETED_RETENTION_DAYS" => it }.compact) }

    expect(promises).to eq([ 30, 90, nil, nil ].map { [ described_class::Promise.new(days: it, ended_at: nil) ] })
  end

  it "lists every time it has promised, oldest first, starting with the one before the first publishing" do
    publish_retention(30, before: "forever", at: first_of_march)
    publish_retention(90, before: 30, at: second_of_march)

    promises = described_class.promises

    expect(promises.map(&:to_h)).to eq([
      { days: nil, ended_at: first_of_march }, { days: 30, ended_at: second_of_march }, { days: 90, ended_at: nil }
    ])
  end

  it "takes the order of publishing from the time, then from which came first" do
    publish_retention(60, before: 45, at: second_of_march)
    publish_retention(90, before: 60, at: second_of_march)
    publish_retention(45, before: 14, at: first_of_march)

    expect(described_class.promises.map(&:days)).to eq([ 14, 45, 60, 90 ])
  end

  it "counts a setting whatever policy holds it, and passes over versions without one" do
    publish_retention(60, before: 30, at: first_of_march, policy: "privacy")
    create(:policy_version, number: 7, published_at: first_of_march + 1.hour, settings: {})
    publish_retention(90, before: 60, at: second_of_march, policy: "another")

    promises = described_class.promises

    expect(promises.map(&:to_h)).to eq([
      { days: 30, ended_at: first_of_march }, { days: 60, ended_at: second_of_march }, { days: 90, ended_at: nil }
    ])
  end

  it "answers the time in force to those who ask for one" do
    publish_retention(90, before: 30, at: first_of_march)
    after_ninety = described_class.days
    publish_retention("forever", before: 90, at: second_of_march)

    expect([ after_ninety, described_class.days ]).to eq([ 90, nil ])
  end

  it "tells a number, forever and a time it can't read apart" do
    deployed = [ "90", "never", "30d" ].map { described_class.in_force({ "DELETED_RETENTION_DAYS" => it }) }
    publish_retention("forever", before: 30, at: first_of_march)
    published = described_class.in_force({ "DELETED_RETENTION_DAYS" => "30d" })
    publish_retention("soon", before: 30, at: second_of_march)

    expect([ *deployed, published, described_class.in_force ]).to eq([ 90, "forever", nil, "forever", nil ])
  end

  it "keeps 90 days what was deleted before a change from 90 to 30, and 30 what came after" do
    publish_retention_changes(90, [ 30, first_of_march ])

    expect([ days_kept(first_of_march - 1.day), days_kept(first_of_march + 1.day) ]).to eq([ 90, 30 ])
  end

  it "keeps everything 90 days after a change from 30 to 90" do
    publish_retention_changes(30, [ 90, first_of_march ])

    expect([ days_kept(first_of_march - 1.day), days_kept(first_of_march + 1.day) ]).to eq([ 90, 90 ])
  end

  it "never lets go of what was deleted under forever, and keeps 30 days what came after" do
    publish_retention_changes("forever", [ 30, first_of_march ])

    expect([ days_kept(first_of_march - 1.day), days_kept(first_of_march + 1.day) ]).to eq([ "forever", 30 ])
  end

  it "loses nothing when 90 becomes 30 and then 90 again the same day" do
    publish_retention_changes(90, [ 30, first_of_march ], [ 90, first_of_march + 2.hours ])

    kept = [ -1.hour, 1.hour, 3.hours ].map { days_kept(first_of_march + it) }

    expect(kept).to eq([ 90, 90, 90 ])
  end

  it "remembers a longer time that came and went, for what was deleted before it ended" do
    publish_retention_changes(30, [ 90, first_of_march ], [ 30, first_of_march + 10.days ], [ 60, first_of_march + 20.days ])

    kept = [ -1, 5, 15, 25 ].map { days_kept(first_of_march + it.days) }

    expect(kept).to eq([ 90, 90, 60, 60 ])
  end

  it "adds a version's time before it only where the version ahead of it says something else" do
    publish_retention(30, before: 90, at: first_of_march)
    publish_retention(60, before: 14, at: second_of_march)
    publish_retention(45, before: 60, at: second_of_march + 1.day)

    expect(described_class.promises.map(&:to_h)).to eq([
      { days: 90, ended_at: first_of_march }, { days: 30, ended_at: second_of_march }, { days: 14, ended_at: second_of_march },
      { days: 60, ended_at: second_of_march + 1.day }, { days: 45, ended_at: nil }
    ])
  end

  it "remembers a removed version's time from the one after it" do
    publish_retention_changes(30, [ 30, first_of_march ], [ 90, first_of_march + 10.days ], [ 30, first_of_march + 20.days ])
    remove(2)

    expect([ 15, 25 ].map { days_kept(first_of_march + it.days) }).to eq([ 90, 30 ])
  end

  it "remembers the time of a removed first version, but not the time before it" do
    publish_retention_changes("forever", [ 60, first_of_march ], [ 30, first_of_march + 10.days ])
    remove(1)

    expect([ -1, 5, 15 ].map { days_kept(first_of_march + it.days) }).to eq([ 60, 60, 30 ])
  end

  it "remembers only the later of two versions removed in a row" do
    publish_retention_changes(30, [ 30, first_of_march ], [ 90, first_of_march + 10.days ], [ 60, first_of_march + 20.days ], [ 30, first_of_march + 30.days ])
    remove([ 2, 3 ])

    expect([ 15, 25, 35 ].map { days_kept(first_of_march + it.days) }).to eq([ 60, 60, 30 ])
  end

  it "forgets the time of a removed last version" do
    publish_retention_changes(30, [ 30, first_of_march ], [ 90, first_of_march + 10.days ])
    remove(2)

    expect(days_kept(first_of_march + 15.days)).to eq(30)
  end

  # The reference knows every time that ever held, and when it ended; it never reads what is stored.
  it "agrees with a plain count over random histories, and never lets go early when versions with neighbors are removed" do
    random = Random.new(RSpec.configuration.seed)
    project = create(:project)
    early, late = [], []

    60.times do |round|
      PolicyVersion.delete_all
      times = Array.new(random.rand(2..7)) { [ 7, 30, 60, 90, "forever" ].sample(random:) }
      moments = Array.new(times.size - 1) { random.rand(0..40) }.sort.map { first_of_march + it.days }
      publish_retention_changes(times.first, *times.drop(1).zip(moments))
      removed = round.odd? ? (2..times.size - 2).step(2).to_a : []
      remove(removed)

      (moments + Array.new(4) { first_of_march + random.rand(-5..45).days + one_tick }).each do |deleted_at|
        held = times.zip(moments).filter_map { |days, ended_at| days if ended_at.nil? || deleted_at <= ended_at }
        kept = held.include?("forever") ? nil : held.max
        project.update_columns(discarded_at: deleted_at)
        [ 7, 30, 60, 90, 20_000 ].each do |days|
          found = due?(project, at: deleted_at + days.days + 1.second)
          expected = kept.present? && days >= kept
          early << [ times, moments, removed, deleted_at, days ] if found && !expected
          late << [ times, moments, deleted_at, days ] if expected && !found && removed.empty?
        end
      end
    end

    expect(early).to be_empty
    expect(late).to be_empty
  end

  it "gives a thing deleted at the very moment of a change the longer time" do
    change = first_of_march + Rational(123_456, 1_000_000)
    publish_retention_changes(90, [ 30, change ])

    expect([ days_kept(change), days_kept(change + one_tick) ]).to eq([ 90, 30 ])
  end

  it "counts every one of several changes at the same moment" do
    publish_retention_changes(30, [ "forever", first_of_march ], [ 60, first_of_march ], [ 30, first_of_march ])

    expect([ days_kept(first_of_march), days_kept(first_of_march + one_tick) ]).to eq([ "forever", 30 ])
  end

  it "counts whole days on the app's clock when the hour changes, and the exact moment of a change in any zone" do
    publish_retention_changes(90, [ 30, first_of_march ])

    kept = Time.use_zone("America/New_York") do
      [ first_of_march, first_of_march + one_tick ].map { days_kept(it.in_time_zone) }
    end

    expect(kept).to eq([ 90, 30 ])
  end

  it "no longer looks at the deploy setting once a time is published" do
    publish_retention_changes(90, [ 30, first_of_march ])
    unset = described_class.promises({})

    others = [ "7", "never", "30d" ].map { { "DELETED_RETENTION_DAYS" => it } }

    expect(others.map { described_class.promises(it) }).to all(eq(unset))
    expect(others.map { described_class.problem(it) }).to all(be_nil)
    expect(unset.first.days).to eq(90)
  end

  it "says nothing is wrong when forever is published" do
    publish_retention("forever", before: 30, at: first_of_march)

    expect(described_class.problem).to be_nil
  end

  it "lets nothing go when any stored time can't be read, and says where it is" do
    project = create(:project).tap { it.update_columns(discarded_at: first_of_march) }
    publish_retention(30, before: "a while", at: first_of_march, policy: "privacy")
    publish_retention(30, before: 30, at: second_of_march, policy: "privacy")

    expect(described_class.promises).to eq([ described_class::Promise.new(days: nil, ended_at: nil) ])
    expect(due?(project, at: first_of_march + 50.years)).to be(false)
    expect(described_class.problem).to include("version 1 of privacy", '"a while"')
  end

  it "can't read settings that are broken, a missing time, or no time at all" do
    version = create(:policy_version, settings: {})
    broken = [ "{", "null", "[]", '{"Deleted_after":{"days":90,"before":30}}',
      '{"theme":"dark"}', '{"deleted_after":{"days":90,"before":30},"theme":"dark"}', '"deleted_after"', '{"deleted_after":null}', '{"deleted_after":{}}', '{"deleted_after":{"days":30}}',
      '{"deleted_after":{"days":0,"before":30}}', '{"deleted_after":{"days":"30","before":30}}' ]

    unnoticed = broken.reject do |settings|
      PolicyVersion.where(id: version.id).update_all([ "settings = ?", settings ])
      described_class.promises.map(&:to_h) == [ { days: nil, ended_at: nil } ] && described_class.problem
    end

    expect(unnoticed).to be_empty
  end

  it "makes nothing due when there are no promises at all" do
    project = create(:project).tap { it.update_columns(discarded_at: 1.year.ago) }

    due = Project.where(described_class.due(Project.arel_table[:discarded_at], []))

    expect(due).not_to include(project)
  end

  it "reads the stored times from the database every time, and never the text of a policy" do
    publish_retention(90, before: 30, at: first_of_march)
    reads = []
    record = ->(*, payload) { reads << payload[:sql] if payload[:sql].include?("policy_versions") && !payload[:cached] }

    PolicyVersion.cache do
      ActiveSupport::Notifications.subscribed(record, "sql.active_record") { 2.times { described_class.promises } }
    end

    expect(reads.size).to eq(2)
    expect(reads.join).not_to match(/\*|sections|facts|note/)
  end

  describe "what is still kept longer than something deleted now" do
    def kept_longer(at) = travel_to(at) { described_class.kept_longer.map { [ it.from, it.until, it.days ] } }

    def day(number) = first_of_march + number.days

    it "is nothing while only one time was told, or once a longer one is" do
      untouched = kept_longer(day(0))
      publish_retention_changes(30, [ 90, day(1) ])

      expect([ untouched, kept_longer(day(2)) ]).to all(be_empty)
    end

    it "is what was deleted before the time got shorter, until the last of it has gone" do
      publish_retention_changes(90, [ 30, day(0) ])

      expect([ 1, 90, 91 ].map { kept_longer(day(it)) }).to eq([ [ [ nil, day(0), 90 ] ], [ [ nil, day(0), 90 ] ], [] ])
    end

    it "gives each time its own stretch after several changes, and starts again from what is left" do
      publish_retention_changes(90, [ 60, day(0) ], [ 30, day(50) ])

      expect(kept_longer(day(51))).to eq([ [ nil, day(0), 90 ], [ day(0), day(50), 60 ] ])
      expect(kept_longer(day(100))).to eq([ [ nil, day(50), 60 ] ])
    end

    it "stretches to the last time that was as long" do
      publish_retention_changes(90, [ 30, day(0) ], [ 90, day(1) ], [ 30, day(2) ])

      expect(kept_longer(day(3))).to eq([ [ nil, day(2), 90 ] ])
    end

    it "never ends for what was deleted under forever" do
      publish_retention_changes("forever", [ 30, day(0) ])

      expect(kept_longer(day(40_000))).to eq([ [ nil, day(0), nil ] ])
    end

    it "remembers the time of a version that was removed" do
      publish_retention_changes(30, [ 90, day(0) ], [ 14, day(1) ])
      remove(1)

      expect(kept_longer(day(2))).to eq([ [ nil, day(1), 90 ] ])
    end

    it "is nothing when forever is in force, or a time can't be read and nothing goes" do
      publish_retention_changes(90, [ "forever", day(0) ])
      forever = kept_longer(day(1))
      publish_retention("soon", before: 30, at: day(1))

      expect([ forever, kept_longer(day(2)) ]).to all(be_empty)
    end

    it "agrees with what is really kept, over random histories" do
      random = Random.new(RSpec.configuration.seed)
      3.times do
        PolicyVersion.delete_all
        times = Array.new(5) { [ 7, 14, 30, 60, 90 ].sample(random:) }
        publish_retention_changes(times.first, *times.drop(1).each_with_index.map { |days, index| [ days, day(index) ] })

        told = travel_to(day(4)) { described_class.kept_longer }

        4.times do |index|
          deleted_at = day(index) - 1.hour
          line = told.find { deleted_at <= it.until && (it.from.nil? || deleted_at > it.from) }
          expect(line&.days || times.last).to eq(days_kept(deleted_at)), times.inspect
        end
      end
    end
  end

  describe "the deploy setting once a version holds a time" do
    def unused(value) = described_class.unused_setting({ "DELETED_RETENTION_DAYS" => value }.compact)

    it "is in use while nothing is published" do
      expect([ nil, "45", "never", "soon" ].map { unused(it) }).to all(be_nil)
    end

    it "is named when it says something else, or can't be read" do
      publish_retention(60, before: 30, at: 1.day.ago)

      expect([ nil, " ", "60", " 60 " ].map { unused(it) }).to all(be_nil)
      expect([ "45", "never", "soon" ].map { unused(it) }).to eq([ "45", "never", "soon" ])
    end

    it "tells forever from a value it can't read" do
      publish_retention("forever", before: 30, at: 1.day.ago)

      expect([ unused("never"), unused("soon"), unused("30") ]).to eq([ nil, "soon", "30" ])
    end

    it "is named while the published time can't be read either" do
      publish_retention("x", before: 30, at: 1.day.ago)

      expect([ unused("soon"), unused("30") ]).to eq([ "soon", "30" ])
    end
  end
end
