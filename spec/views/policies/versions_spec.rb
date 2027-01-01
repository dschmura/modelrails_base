require "rails_helper"

RSpec.describe "How a policy version and its history look", type: :view do
  def section(key, heading: key.titleize, html: "<p>#{key} words</p>", included: true)
    { "key" => key, "heading" => heading, "choice" => "own", "included" => included, "source" => html, "html" => html }
  end

  def page = Capybara.string(rendered)

  def words(key, **values) = I18n.t("policy_documents.#{key}", **values)

  def long_date(time) = I18n.l(time.to_date, format: :long)

  describe "a version" do
    def show(version, **locals) = render("policies/versions/version", version: version, **locals)

    def headings = page.all("h1, h2, h3, h4, h5, h6").map { |heading| [ heading.tag_name, heading.text ] }

    it "shows the title, then each section's heading and text" do
      version = create(:policy_version, sections: [ section("about"), section("photos") ])

      show(version)

      expect(headings).to eq([ [ "h1", version.document.title ], [ "h2", "About" ], [ "h2", "Photos" ] ])
      expect(page.all(".lexxy-content p").map(&:text)).to eq([ "about words", "photos words" ])
    end

    it "leaves out a section that is switched off" do
      version = create(:policy_version, sections: [ section("about"), section("photos", included: false) ])

      show(version)

      expect(page).to have_text("about words")
      expect(page).to have_no_text(/photos/i)
    end

    it "gives the day it was published" do
      version = create(:policy_version, published_at: Time.zone.local(2026, 3, 9, 15), created_at: Time.zone.local(2026, 5, 1))

      show(version)

      expect(page).to have_text(words("version.last_updated_html", date: long_date(version.published_at)))
      expect(page).to have_css("time[datetime='2026-03-09']", count: 1)
    end

    it "gives no date when the standard words have none" do
      version = build(:policy_version, number: 0, published_at: nil)

      show(version)

      expect(page).to have_css("h1")
      expect(page).to have_no_css("time")
    end

    it "marks its words with the language they were stored in" do
      version = create(:policy_version)
      allow(version).to receive(:locale).and_return(:fr)

      show(version)

      expect(page).to have_css("h1[lang=fr]")
      expect(page).to have_css("[lang=fr] h2", text: "About")
      expect(page).to have_css("[lang=fr] .lexxy-content", text: "Be kind.")
    end

    it "cleans the stored text again" do
      unsafe = %(<p onclick="steal()">Be <strong>kind</strong>.<img src="x" onerror="steal()"> <a href="javascript:steal()">Read</a></p>)
      version = create(:policy_version, sections: [ section("about", html: unsafe) ])

      show(version)

      expect(page.find(".lexxy-content").native.inner_html.strip).to eq("<p>Be <strong>kind</strong>. Read</p>")
    end

    it "fills in nothing, so braces stay as they were published" do
      version = create(:policy_version, sections: [ section("about", html: "<p>{app_name} and {operator_contact}</p>") ])

      show(version)

      expect(page).to have_text("{app_name} and {operator_contact}")
    end

    it "shows a heading as text, whatever it holds" do
      version = create(:policy_version, sections: [ section("about", heading: "Us <em>& you</em>") ])

      show(version)

      expect(page).to have_css("h2", exact_text: "Us <em>& you</em>")
    end

    it "never names the publisher" do
      publisher = create(:user, first_name: "Ana", last_name: "Ruiz")
      version = create(:policy_version, publisher: publisher)

      show(version)

      expect(version.publisher_name).to eq("Ana Ruiz")
      expect(page).to have_css("h1")
      expect(rendered).not_to match(/Ana|Ruiz/)
      expect(rendered).not_to include(publisher.email_address)
    end

    it "says nothing about its state unless told" do
      show(create(:policy_version))

      expect(page).to have_css("h1")
      expect(page).to have_no_css("[role=note]")
    end

    it "says when it is an earlier version, above the title" do
      show(create(:policy_version), state: :superseded)

      expect(page).to have_css("[role=note]:has(~ h1)", text: words("version.superseded"))
      expect(page).to have_css("time")
    end

    it "says when it is a preview, and gives no date" do
      show(create(:policy_version), state: :preview)

      expect(page).to have_css("[role=note]:has(~ h1)", text: words("version.preview"))
      expect(page).to have_no_css("time")
    end
  end

  describe "a history" do
    def document = PolicyDocument.find("code_of_conduct")

    def show(versions, &block)
      render("policies/versions/history", document: document, versions: versions, path: ->(version) { "/read/#{version.number}" }, &block)
    end

    def publish(number, *sections, **attributes)
      create(:policy_version, number: number, sections: sections.presence || [ section("about", html: "<p>#{number}</p>") ], **attributes)
    end

    def row(number) = page.find("li", text: words("history.number", number: number))

    it "has an h2, to sit under the page's own title" do
      show([ publish(1) ])

      expect(page).to have_css("h2", exact_text: words("history.heading_html", title: document.title), normalize_ws: true)
      expect(page).to have_css("h1, h2, h3, h4, h5, h6", count: 1)
    end

    it "lists the newest first, whatever order it is given, each with its link and date" do
      first = publish(1, published_at: Time.zone.local(2026, 3, 9))
      second = publish(2, published_at: Time.zone.local(2026, 4, 2))

      show([ first, second ])

      expect(page.all("ol > li a").map { |link| [ link.text, link[:href] ] })
        .to eq([ [ words("history.number", number: 2), "/read/2" ], [ words("history.number", number: 1), "/read/1" ] ])
      expect(row(2)).to have_css("time[datetime='2026-04-02']", exact_text: long_date(second.published_at))
      expect(row(1)).to have_css("time[datetime='2026-03-09']", exact_text: long_date(first.published_at))
    end

    it "shows a version's note, as text" do
      show([ publish(1), publish(2, note: "Added <b>photos</b>") ])

      expect(row(2)).to have_css("p", exact_text: "Added <b>photos</b>")
    end

    it "leaves no empty line when a version has no note" do
      show([ publish(1), publish(2, note: nil) ])

      expect(row(2)).to have_css("p")
      expect(page.all("li p").map(&:text).map(&:squish)).to all(be_present)
    end

    it "names the sections each version changed" do
      first = publish(1, section("about"), section("photos"))
      second = publish(2, section("about"), section("photos", html: "<p>New</p>"))

      show([ second, first ])

      expect(row(2)).to have_css("p", exact_text: words("history.changed_html", names: "Photos"), normalize_ws: true)
    end

    it "doesn't say what a first version changed, since nothing came before it" do
      show([ publish(1, note: "First") ])

      expect(row(1).all("p").map(&:text)).to eq([ "First" ])
    end

    it "says nothing about sections when none changed" do
      first = publish(1, section("about"))
      second = publish(2, section("about"))

      show([ second, first ])

      expect(row(2)).to have_css("time")
      expect(row(2)).to have_no_css("p")
    end

    it "compares the oldest one given with the version before it, though that isn't listed" do
      publish(1, section("about"), section("photos"))
      second = publish(2, section("about"), section("photos", html: "<p>New</p>"))

      show([ second ])

      expect(row(2)).to have_css("p", exact_text: words("history.changed_html", names: "Photos"), normalize_ws: true)
    end

    it "compares a version with the one before it, though the list skips that one" do
      first = publish(1, section("about"), section("photos"))
      publish(2, section("about", html: "<p>New</p>"), section("photos"))
      third = publish(3, section("about", html: "<p>New</p>"), section("photos", html: "<p>New</p>"))

      show([ third, first ])

      expect(row(3)).to have_css("p", exact_text: words("history.changed_html", names: "Photos"), normalize_ws: true)
    end

    it "marks stored words with their language" do
      publish(1)
      version = publish(2, note: "Second")
      allow(version).to receive(:locale).and_return(:fr)

      show([ version ])

      expect(page).to have_css("li p[lang=fr]", exact_text: "Second")
      expect(page).to have_css("li p [lang=fr]", exact_text: "About")
    end

    it "asks the database no more often for a longer history" do
      publish(1)
      publish(2)
      short = count_queries_touching("policy_versions") { show(PolicyVersion.newest_first) }
      (3..6).each { |number| publish(number) }

      long = count_queries_touching("policy_versions") { show(PolicyVersion.newest_first) }

      expect(short).to be_positive
      expect(long).to eq(short)
    end

    it "never names the publisher" do
      publisher = create(:user, first_name: "Ana", last_name: "Ruiz")
      version = publish(1, publisher: publisher)

      show([ version ])

      expect(version.publisher_name).to eq("Ana Ruiz")
      expect(page).to have_css("li", count: 1)
      expect(rendered).not_to match(/Ana|Ruiz/)
      expect(rendered).not_to include(publisher.email_address)
    end

    it "gives each version to the page, which can add to it" do
      show([ publish(1), publish(2) ]) { |version| "Added to #{version.number}" }

      expect(row(1)).to have_text("Added to 1")
      expect(row(2)).to have_text("Added to 2")
    end

    it "says so when nothing is published" do
      show([])

      expect(page).to have_css("h2")
      expect(page).to have_css("p", exact_text: words("history.none"))
      expect(page).to have_no_css("ol")
    end
  end
end
