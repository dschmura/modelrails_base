require "rails_helper"

RSpec.describe CookieList do
  def words(key, **values) = I18n.t("cookie_list.#{key}", **values)

  def row(name, key, lasts:, refusal: words("cookies.#{key}.refusal"))
    { "name" => name, "purpose" => words("cookies.#{key}.purpose"), "lasts" => lasts, "refusal" => refusal }
  end

  def one_year = words("length.year").upcase_first

  def listed(name) = described_class.rows.find { it["name"] == name }

  def consent_cookie = Biscuit.configuration.cookie_name

  def list_also(**cookies)
    listed = Rails.application.config.cookie_classification.merge(cookies)
    allow(Rails.application.config).to receive(:cookie_classification).and_return(listed)
  end

  def keep_rails_session_for(length)
    options = Rails.application.config.session_options.merge(expire_after: length)
    allow(Rails.application.config).to receive(:session_options).and_return(options)
  end

  def visits = { category: :analytics, reason: "counts visits", words: "visits", lasts: 30.days }

  def with_words(key, locale: I18n.default_locale, **said)
    available = I18n.available_locales
    I18n.available_locales = available | [ locale ]
    I18n.backend.store_translations(locale, cookie_list: { cookies: { key => said } })
    yield
  ensure
    I18n.available_locales = available
    I18n.backend.reload!
  end

  it "says what each of the template's cookies is for, how long it stays and whether it can be refused" do
    rails_session = Rails.application.config.session_options[:key]
    keep_rails_session_for(nil)

    rows = described_class.rows

    expect(rows).to include(
      row("session_id", "session_id", lasts: words("cookies.session_id.lasts", time: words("length.days", count: 90))),
      row(rails_session, "rails_session", lasts: words("length.browser").upcase_first),
      row("theme", "theme", lasts: one_year),
      row("sidebar_collapsed", "sidebar_collapsed", lasts: one_year),
      row("markdowndocs_mode", "markdowndocs_mode", lasts: one_year)
    )
  end

  it "has words for every cookie on the list, in the list's order" do
    list_optional_cookie

    rows = described_class.rows

    expect(rows.pluck("name")).to eq(Rails.application.config.cookie_classification.keys.map(&:to_s))
    expect(rows.flat_map(&:values)).to all(be_present)
  end

  it "can be stored as JSON and read back the same" do
    rows = described_class.rows

    expect(JSON.parse(rows.to_json)).to eq(rows)
  end

  it "follows the session's length when an app changes it" do
    allow(Session).to receive(:absolute_timeout).and_return(14.days)

    lasts = listed("session_id")["lasts"]

    expect(lasts).to eq(words("cookies.session_id.lasts", time: words("length.days", count: 14)))
  end

  it "follows the length an app gives Rails' own session, as a length or in seconds" do
    rails_session = Rails.application.config.session_options[:key]

    said = [ 14.days, 14.days.to_i ].map do |length|
      keep_rails_session_for(length)
      listed(rails_session)["lasts"]
    end

    expect(said).to all(eq(words("length.days", count: 14)))
  end

  it "says one year for 365 days and for a calendar year, and whole days, never none, for any other length" do
    said = [ 365.days, 1.year, 8.hours, 400.days ].map do |length|
      list_also(theme: { category: :necessary, words: "theme", lasts: length })
      listed("theme")["lasts"]
    end

    expect(said).to eq([ one_year, one_year, words("length.days", count: 1), words("length.days", count: 400) ])
  end

  it "has nothing optional, and no consent cookie, while every cookie is necessary" do
    list_only_necessary_cookies

    expect(described_class.optional?).to be false
    expect(listed(consent_cookie)).to be_nil
  end

  it "lists an optional cookie as one people can refuse, and the cookie that remembers their choices" do
    list_also(_visits: visits)
    allow(Biscuit.configuration).to receive(:cookie_expires_days).and_return(180)

    optional, consent, counted = with_words(:visits, purpose: "Counts visits", lasts: "%{time}") do
      [ described_class.optional?, listed(consent_cookie), listed("_visits") ]
    end

    expect(optional).to be true
    expect(consent).to eq(row(consent_cookie, "biscuit_consent", lasts: words("length.days", count: 180)))
    expect(counted).to eq("name" => "_visits", "purpose" => "Counts visits", "lasts" => words("length.days", count: 30), "refusal" => words("can_refuse"))
  end

  it "fails, naming the key, for a cookie without words" do
    list_also(_visits: visits)

    expect { described_class.rows }.to raise_error(I18n::MissingTranslationData, /cookie_list\.cookies\.visits\.purpose/)
  end

  it "looks for the words under the cookie's own name when none are given" do
    list_also(_without_words: visits.except(:words))

    expect { described_class.rows }.to raise_error(I18n::MissingTranslationData, /cookie_list\.cookies\._without_words\.purpose/)
  end

  it "fails, naming the cookie and what to give, when nothing says how long it stays" do
    list_also(theme: { category: :necessary, words: "theme" })

    expect { described_class.rows }.to raise_error(ArgumentError, /theme.*lasts:.*nil/)
  end

  it "reads the default locale while another is active" do
    purpose = words("cookies.theme.purpose")

    with_words(:theme, locale: :fr, purpose: "Retient le thème") do
      I18n.with_locale(:fr) { expect(listed("theme")["purpose"]).to eq(purpose) }
    end
  end
end
