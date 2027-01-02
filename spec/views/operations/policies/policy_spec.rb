require "rails_helper"

RSpec.describe "How operators see a policy in their list", type: :view do
  def code_of_conduct = PolicyDocument.find("code_of_conduct")

  def words(key, **values) = I18n.t("operations.policies.#{key}", **values)

  def publish(**attributes) = create(:policy_version, **attributes)

  describe "a policy" do
    def show(version, required: true)
      allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(required)
      Capybara.string(render("operations/policies/policy", document: code_of_conduct, version: version))
    end

    def changed(names) = words("policy.changed", names: names)

    def warning_on(page) = page.all("p").map { |line| line.text.squish }.grep(/#{Regexp.escape(changed("").strip)}/)

    it "says which version is current, when it was published and by whom" do
      publisher = create(:user, first_name: "Ana", last_name: "Ruiz")
      version = publish(number: 3, publisher: publisher, published_at: Time.zone.local(2027, 1, 4, 15))

      page = show(version)

      expect(page).to have_css("h2", exact_text: code_of_conduct.title)
      date = I18n.l(Date.new(2027, 1, 4), format: :long)
      expect(page).to have_css("p", exact_text: words("policy.current_html", number: 3, date: date, name: "Ana Ruiz"), normalize_ws: true)
      expect(page).to have_css("time[datetime='2027-01-04']", count: 1)
      expect(page).to have_no_text(words("policy.standard"))
    end

    it "still says who published it once they have left" do
      publisher = create(:user, first_name: "Ana", last_name: "Ruiz")
      version = publish(publisher: publisher)
      publisher.destroy!

      page = show(PolicyVersion.find(version.id))

      expect(page).to have_text("Ana Ruiz")
    end

    it "says so when nobody's name was recorded" do
      version = publish(publisher: nil)

      page = show(version)

      expect(page).to have_css("p", text: words("no_name"))
    end

    it "shows a name as text, whatever it holds" do
      version = publish(publisher: create(:user, first_name: "<b>Ana</b>", last_name: "Ruiz"))

      page = show(version)

      expect(page).to have_text("<b>Ana</b> Ruiz")
    end

    it "says the standard wording hasn't been reviewed while nothing is published" do
      page = show(nil)

      expect(page.all("p").map { |line| line.text.squish }).to eq([ words("policy.standard") ])
      expect(page).to have_no_css("time")
    end

    it "says nobody sees a policy that stays hidden until it is published, and no more once it is" do
      add_content_policy(hidden_until_published: true)
      said_of = ->(version) { Capybara.string(render("operations/policies/policy", document: PolicyDocument.find("content"), version: version)).all("p").map { it.text.squish } }

      unpublished = said_of.(nil)
      published = said_of.(publish(policy: "content"))

      expect(unpublished).to eq([ words("policy.unpublished") ])
      expect(published).to be_present
      expect(published).not_to include(words("policy.unpublished"), words("policy.standard"))
    end

    it "says people don't see the standard wording while the setting is off" do
      page = show(nil, required: false)

      expect(page.all("p").map { |line| line.text.squish }).to eq([ words("policy.standard"), words("policy.hidden") ])
    end

    it "says people don't see a published version either while the setting is off" do
      page = show(publish, required: false)

      expect(page).to have_css("p time")
      expect(page).to have_css("p", exact_text: words("policy.hidden"), normalize_ws: true)
    end

    it "doesn't say that while the setting is on" do
      page = show(publish)

      expect(page).to have_css("h2")
      expect(page).to have_no_text(words("policy.hidden"))
    end

    it "says the app's name has changed since a version that mentions it" do
      version = publish(facts: { "app_name" => "An earlier name" })

      page = show(version)

      expect(warning_on(page)).to eq([ changed(words("policy.mentions.app_name")) ])
    end

    it "names everything that has changed, whatever a policy can mention" do
      named = PolicyFacts.current.except(*PolicyFacts::TIMES)
      version = publish(facts: named.transform_values { "An earlier value" })

      page = show(version)

      names = named.keys.map { |name| words("policy.mentions.#{name}") }
      expect(names.size).to be >= 2
      expect(warning_on(page)).to eq([ changed(names.to_sentence) ])
    end

    [ [ "given", nil, "help@example.com" ], [ "taken away", "help@example.com", nil ] ].each do |what, before, now|
      it "says the contact has changed when one was #{what} since" do
        allow(Operator).to receive(:contact).and_return(now)
        version = publish(facts: { "operator_contact" => before })

        page = show(version)

        expect(warning_on(page)).to eq([ changed(words("policy.mentions.operator_contact")) ])
      end
    end

    it "gives no warning while what it mentions is as it was" do
      version = publish(facts: PolicyFacts.current)

      page = show(version)

      expect(page).to have_css("h2")
      expect(warning_on(page)).to be_empty
    end

    it "gives no warning about something the version never mentioned" do
      allow(Operator).to receive(:contact).and_return("help@example.com")
      version = publish(facts: PolicyFacts.current.slice("app_name"))

      page = show(version)

      expect(page).to have_css("h2")
      expect(warning_on(page)).to be_empty
    end
  end

  describe "a published policy whose app has changed since" do
    # The template's own list, whatever an app replaces it with.
    def privacy = PolicyDocument.find("privacy", paths: [ Rails.root.join("config/policies.yml") ])

    def heading(key) = I18n.t("privacy_policy.#{key}.heading")

    def set_up_app(contact: "help@example.com", passwords: :enabled, **settings)
      allow(Rails.configuration.x.operator).to receive(:contact).and_return(contact)
      allow(Rails.configuration.x.authentication).to receive(:passwords).and_return(passwords)
      names = %w[DELETED_RETENTION_DAYS BACKUP_PATH BACKUP_RETENTION_DAYS OBJECT_STORAGE_BUCKET]
      stub_const("ENV", ENV.to_h.except(*names).merge(settings.stringify_keys))
    end

    def publish_privacy
      PolicyEdit.start(privacy).tap do |edit|
        edit.sections_attributes = edit.sections.to_h { |section| [ section.key, { choice: "standard", digest: section.digest } ] }
      end.publish(by: create(:user))
    end

    # What the list says has changed: the line about values, and the sections to read again.
    def said_about(version)
      page = Capybara.string(render("operations/policies/policy", document: privacy, version: version))
      lines = page.all("p").map { |line| line.text.squish }
      sections = page.all("p", text: words("policy.read_again_html", names: "").strip).flat_map { |line| line.all("[lang]").map(&:text) }
      [ lines.grep(/#{Regexp.escape(words("policy.changed", names: "").strip)}/), sections ]
    end

    folder, bucket, off = { BACKUP_PATH: "/backups" }, { OBJECT_STORAGE_BUCKET: "example" }, {}
    passwords_off = { passwords: :disabled }
    {
      "backups moved from a folder to a bucket" => [ folder, bucket, %w[others backups] ],
      "backups moved from a bucket to a folder" => [ bucket, folder, %w[others backups] ],
      "backups were switched off" => [ folder, off, %w[backups] ],
      "backups were switched on" => [ off, folder, %w[backups] ],
      "backups are kept for another number of days" => [ folder, folder.merge(BACKUP_RETENTION_DAYS: "60"), %w[backups] ],
      "passwords were switched off" => [ off, passwords_off, %w[others] ],
      "passwords were switched on" => [ passwords_off, off, %w[others] ],
      "a contact was set" => [ { contact: nil }, off, %w[requests] ]
    }.each do |what, (before, after, keys)|
      it "names the sections to read again when #{what}, and no section else" do
        set_up_app(**before)
        version = publish_privacy
        set_up_app(**after)

        expect(said_about(version)).to eq([ [], keys.map { |key| heading(key) } ])
      end
    end

    it "names a section the app has reworded" do
      set_up_app
      version = publish_privacy
      I18n.backend.store_translations(I18n.default_locale, privacy_policy: { sales: { body: "We sell nothing." } })

      expect(said_about(version)).to eq([ [], [ heading("sales") ] ])
    ensure
      I18n.backend.reload!
    end

    it "says another contact only once" do
      set_up_app
      version = publish_privacy
      set_up_app(contact: "hello@example.com")

      expect(said_about(version)).to eq([ [ words("policy.changed", names: words("policy.mentions.operator_contact")) ], [] ])
    end

    it "says nothing while nothing has changed, whatever the deploy setting for deleted things is now" do
      set_up_app(**folder)
      version = publish_privacy
      set_up_app(**folder, DELETED_RETENTION_DAYS: "90")

      expect(said_about(version)).to eq([ [], [] ])
    end
  end

  describe "the page that lists them" do
    it "has a title, and a row for each policy" do
      assign(:versions, { code_of_conduct => publish })

      page = Capybara.string(render(template: "operations/policies/index"))

      expect(view.content_for(:title)).to eq(words("index.title"))
      expect(page).to have_css("h1", exact_text: words("index.title"), normalize_ws: true)
      expect(page).to have_css("ul > li", count: 1)
      expect(page.find("li")).to have_css("h2", exact_text: code_of_conduct.title)
      expect(page.find("li")).to have_css("time")
    end
  end

  describe "who published a version" do
    def show(version) = Capybara.string(render("operations/policies/publisher", version: version))

    it "gives the name kept with the version" do
      page = show(publish(publisher: create(:user, first_name: "Ana", last_name: "Ruiz")))

      expect(page).to have_css("p", exact_text: words("publisher", name: "Ana Ruiz"))
    end

    it "says so when no name was recorded" do
      page = show(publish(publisher: nil))

      expect(page).to have_css("p", exact_text: words("publisher", name: words("no_name")))
    end
  end
end
