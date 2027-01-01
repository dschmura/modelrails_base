require "rails_helper"

RSpec.describe "The code of conduct page, once its words can be published", type: :request do
  def read_page(required: true)
    allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(required)
    get code_of_conduct_path
    Capybara.string(response.body)
  end

  def publish_with_opening(text, number:, **attributes)
    sections = PolicyDocument.find("code_of_conduct").standard_version.sections
    sections.first["html"] = "<p>#{text}</p>"
    create(:policy_version, number: number, sections: sections, **attributes)
  end

  def standard_opening
    first_section = PolicyDocument.find("code_of_conduct").standard_version.shown_sections.first
    Capybara.string(first_section["html"]).first("p, li").text
  end

  def last_updated(date)
    I18n.t("policy_documents.version.last_updated_html", date: I18n.l(date, format: :long))
  end

  def all_versions = I18n.t("policy_documents.version.all")

  def version_sent_by(button) = button.ancestor("form").find("input[name=version]", visible: :all).value

  def reads_of_versions
    reads = []
    record = lambda do |event|
      sql, name, cached = event.payload.values_at(:sql, :name, :cached)
      reads << sql if sql.include?("policy_versions") && name != "SCHEMA" && !cached
    end
    ActiveSupport::Notifications.subscribed(record, "sql.active_record") { yield }
    reads
  end

  describe "with a version published" do
    it "shows the newest one's words and date, and links to them all" do
      publish_with_opening("Be kind.", number: 1)
      publish_with_opening("Be kinder.", number: 2, published_at: Time.zone.local(2026, 12, 20, 12))

      page = read_page

      expect(page).to have_text("Be kinder.")
      expect(page).to have_text(last_updated(Date.new(2026, 12, 20)))
      expect(page).to have_link(all_versions, href: policy_versions_path("code-of-conduct"))
      expect(page).to have_no_text("Be kind.")
      expect(page).to have_no_text(standard_opening)
    end

    it "sends the number shown with someone's agreement" do
      publish_with_opening("Be kind.", number: 1)
      publish_with_opening("Be kinder.", number: 2)
      sign_in(create(:user))

      page = read_page

      expect(version_sent_by(page.find_button(I18n.t("code_of_conducts.show.agree")))).to eq("2")
      expect(page).to have_button(I18n.t("code_of_conducts.show.sign_out"))
    end

    it "is not found while the setting is off" do
      publish_with_opening("Be kind.", number: 1)

      read_page(required: false)

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "with nothing published" do
    it "shows every standard section and the day the words were last revised, with no versions to link to" do
      sections = PolicyDocument.find("code_of_conduct").sections.map(&:heading)

      page = read_page

      expect(page.all("main h2").map(&:text)).to eq(sections)
      expect(page).to have_text(standard_opening)
      expect(page).to have_text(last_updated(User.code_of_conduct_revised_on))
      expect(page).to have_no_link(all_versions)
    end

    it "opens with the sentence that says what everyone agrees to", :template_only do
      page = read_page

      expect(page.find("main")).to have_text(I18n.t("code_of_conducts.show.lede", app_name: I18n.t("application.name")))
    end

    it "sends 0 with someone's agreement, for the standard words" do
      sign_in(create(:user))

      page = read_page

      expect(version_sent_by(page.find_button(I18n.t("code_of_conducts.show.agree")))).to eq("0")
    end
  end

  describe "who is asked to agree" do
    def open_settings(required: true)
      allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(required)
      get edit_settings_profile_path
    end

    def noon_on_the_day_it_was_revised = User.code_of_conduct_revised_on.in_time_zone + 12.hours

    def publish_asking(agreement)
      edit = PolicyEdit.start(PolicyDocument.find("code_of_conduct"))
      edit.assign_attributes(agreement: agreement, note: "Clearer words")
      edit.publish(by: create(:user)) || raise(edit.errors.full_messages.to_sentence)
    end

    def member_who_just_agreed = create(:user, code_of_conduct_accepted_at: Time.current)

    def date_the_standard_words(date)
      allow(User).to receive(:code_of_conduct_revised_on).and_return(date)
    end

    it "stops someone who had agreed when everyone is asked, until they agree again" do
      travel_to noon_on_the_day_it_was_revised
      sign_in(member_who_just_agreed)
      travel 1.hour
      publish_asking("everyone")

      open_settings
      expect(response).to redirect_to(code_of_conduct_path)

      patch code_of_conduct_path, params: { version: 1 }
      open_settings
      expect(response).to have_http_status(:ok)
    end

    it "asks twice when everyone is asked twice in one day" do
      travel_to noon_on_the_day_it_was_revised
      sign_in(create(:user))
      publish_asking("everyone")
      open_settings
      patch code_of_conduct_path, params: { version: 1 }
      travel 1.hour
      publish_asking("everyone")

      open_settings
      expect(response).to redirect_to(code_of_conduct_path)

      patch code_of_conduct_path, params: { version: 2 }
      open_settings
      expect(response).to have_http_status(:ok)
    end

    it "lets someone who had agreed carry on when nobody is asked" do
      travel_to noon_on_the_day_it_was_revised
      sign_in(member_who_just_agreed)
      travel 1.hour
      publish_asking("nobody")

      open_settings

      expect(response).to have_http_status(:ok)
    end

    it "still asks someone who never agreed, though the version asks nobody" do
      sign_in(create(:user))
      publish_asking("nobody")

      open_settings

      expect(response).to redirect_to(code_of_conduct_path)
    end

    it "lets someone carry on once they agree to words dated ahead, and asks again when that day comes" do
      date_the_standard_words(Date.tomorrow)
      sign_in(create(:user))
      open_settings
      expect(response).to redirect_to(code_of_conduct_path)

      patch code_of_conduct_path
      open_settings
      expect(response).to have_http_status(:ok)

      travel 1.day
      open_settings
      expect(response).to redirect_to(code_of_conduct_path)
    end

    it "asks nobody who has agreed, before or after that day, when a first version over words dated ahead asks nobody" do
      date_the_standard_words(Date.tomorrow)
      sign_in(create(:user, code_of_conduct_accepted_at: 1.year.ago))
      publish_asking("nobody")

      open_settings
      expect(response).to have_http_status(:ok)

      travel 2.days
      open_settings
      expect(response).to have_http_status(:ok)
    end

    it "reads the versions once for a page, and not their words" do
      publish_asking("everyone")
      sign_in(member_who_just_agreed)

      reads = reads_of_versions { open_settings }

      expect(response).to have_http_status(:ok)
      expect(reads.size).to eq(1)
      expect(reads.first).not_to match(/sections|\*/)
    end

    it "reads no versions while the setting is off" do
      publish_with_opening("Be kind.", number: 1)
      sign_in(member_who_just_agreed)

      reads = reads_of_versions { open_settings(required: false) }

      expect(response).to have_http_status(:ok)
      expect(reads).to be_empty
    end
  end

  describe "agreeing to the words on the page" do
    def member_on_the_page(**attributes)
      allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(true)
      create(:user, **attributes).tap { |member| sign_in(member) }
    end

    def agree_to(version) = patch(code_of_conduct_path, params: { version: version })

    def changed = I18n.t("policy_documents.agreement.changed")

    it "says so when the words were replaced while someone was reading" do
      member = member_on_the_page
      create(:policy_version, number: 1, published_at: 1.hour.ago)
      create(:policy_version, number: 2, published_at: 1.minute.ago, note: "Added photos")

      agree_to(1)
      follow_redirect!

      page = Capybara.string(response.body)
      expect(page).to have_css("[role=group][tabindex='-1'][autofocus] ~ h1")
      expect(page.find("[autofocus]")).to have_text(changed).and have_text("Added photos")
      expect(version_sent_by(page.find_button(I18n.t("code_of_conducts.show.agree")))).to eq("2")
      expect(member.reload).not_to be_accepted_code_of_conduct
    end

    it "describes that message by the version's note, so a screen reader reads both" do
      member_on_the_page
      create(:policy_version, number: 1, note: "Added photos")

      agree_to(0)
      follow_redirect!

      page = Capybara.string(response.body)
      message = page.find("[role=group][autofocus]")
      expect(page.find("##{message["aria-labelledby"]}")).to have_text(changed, exact: true)
      expect(page.find("##{message["aria-describedby"]}")).to have_text("Added photos", exact: true)
    end

    it "names no description when the version has no note" do
      member_on_the_page
      create(:policy_version, number: 1, note: nil)

      agree_to(0)
      follow_redirect!

      message = Capybara.string(response.body).find("[role=group][autofocus]")
      expect(message).to have_text(changed)
      expect(message["aria-describedby"]).to be_nil
    end

    it "says nothing of a change to someone who only opens the page" do
      member_on_the_page
      create(:policy_version, number: 1, note: "Added photos")

      get code_of_conduct_path

      page = Capybara.string(response.body)
      expect(page).to have_no_text(changed)
      expect(page).to have_no_text("Added photos")
      expect(page).to have_no_css("[autofocus]")
    end

    it "records an agreement to the version that is current" do
      member = member_on_the_page
      create(:policy_version, number: 1, published_at: 1.hour.ago)
      create(:policy_version, number: 2, published_at: 1.minute.ago)

      agree_to(2)

      expect(flash[:notice]).to eq(I18n.t("code_of_conducts.update.agreed"))
      expect(member.reload).to be_accepted_code_of_conduct
    end

    it "doesn't count the standard words just after a first version came out" do
      member = member_on_the_page
      create(:policy_version, number: 1)

      agree_to(0)

      expect(response).to redirect_to(code_of_conduct_path)
      expect(member.reload.code_of_conduct_accepted_at).to be_nil
    end

    it "doesn't count a page that sends no version once one is published" do
      member = member_on_the_page
      create(:policy_version, number: 1)

      patch code_of_conduct_path

      expect(response).to redirect_to(code_of_conduct_path)
      expect(member.reload.code_of_conduct_accepted_at).to be_nil
    end

    it "refuses a version sent as a list" do
      member = member_on_the_page
      create(:policy_version, number: 1)

      agree_to([ "1" ])

      expect(response).to redirect_to(code_of_conduct_path)
      expect(member.reload.code_of_conduct_accepted_at).to be_nil
    end

    it "leaves an agreement as it was when someone who still counts sends an older version" do
      agreed_at = Time.current.change(usec: 0) - 1.hour
      member = member_on_the_page(code_of_conduct_accepted_at: agreed_at)
      create(:policy_version, number: 1, published_at: 1.day.ago)
      create(:policy_version, number: 2, agreement_since: 1.day.ago)

      agree_to(1)

      expect(flash[:notice]).to eq(I18n.t("code_of_conducts.update.agreed"))
      expect(member.reload.code_of_conduct_accepted_at).to eq(agreed_at)
    end

    it "records an agreement when the caller names no version" do
      member = create(:user)
      create(:policy_version, number: 1)

      recorded = member.accept_code_of_conduct!

      expect(recorded).to be(true)
      expect(member.reload).to be_accepted_code_of_conduct
    end

    it "reads the current version from the database each time, past the copy a request keeps" do
      member = create(:user)

      reads = PolicyVersion.cache do
        reads_of_versions { 2.times { member.accept_code_of_conduct!(version_number: 1) } }
      end

      expect(reads.size).to eq(2)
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
