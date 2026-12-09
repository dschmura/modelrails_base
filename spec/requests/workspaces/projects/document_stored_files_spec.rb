require "rails_helper"

# A stored file in a document's body, drawn for a reader in whatever state it is in when the page renders.
RSpec.describe "A document's stored files", type: :request do
  include StoredFileFixtures

  def reader_page_with(state: "ready", alt: "A bar chart", caption: "Sales by quarter")
    user = create(:user)
    workspace = create(:workspace)
    create(:membership, :owner, user: user, workspace: workspace)
    project = create(:project, workspace: workspace, created_by: user)
    resource = create(:resource, project: project, created_by: user, resourceable: create(:document))
    stored_file = stored_file_in(resource.resourceable, workspace, user, state)
    node = { sgid: stored_file.attachable_sgid, "content-type": "image/jpeg", alt:, caption:, width: 800, height: 600 }.compact
    resource.resourceable.update!(body: ActionText::Content.new(ActionController::Base.helpers.content_tag("action-text-attachment", "", node)))
    sign_in(user)
    get workspace_project_resource_path(workspace, project, resource)
    [ Nokogiri::HTML(response.body), stored_file ]
  end

  def stored_file_in(document, workspace, user, state)
    return ready_stored_file(uploader: user, workspace:, holder: document) if state == "ready"

    create(:stored_file, uploader: user, workspace:, holder: document, state:, failure: ("not_allowed" if state == "failed"))
  end

  def figure_of(page) = page.at_css("figure.attachment")

  describe "a ready one" do
    it "draws the image from the serving route at the largest sized copy" do
      page, stored_file = reader_page_with

      expect(figure_of(page).at_css("img")["src"]).to eq(served_path(stored_file, size: 1280))
    end

    it "offers the four sized copies, each with its width" do
      page, stored_file = reader_page_with

      candidates = figure_of(page).at_css("img")["srcset"].split(",").map(&:strip)
      expect(candidates).to eq(StoredFile::SIZES.map { |width| "#{served_path(stored_file, size: width)} #{width}w" })
    end

    it "gives the image its dimensions, lazy loading and the writer's alt text" do
      page, stored_file = reader_page_with

      expect(figure_of(page).at_css("img").attributes.transform_values(&:value)).to include(
        "width" => stored_file.width.to_s, "height" => stored_file.height.to_s, "loading" => "lazy", "alt" => "A bar chart", "sizes" => be_present
      )
    end

    it "shows the writer's caption under the image" do
      page, = reader_page_with

      expect(figure_of(page).at_css("figcaption").text).to eq("Sales by quarter")
    end

    it "leaves the alt text empty when the writer gave none, never the file name" do
      page, = reader_page_with(alt: nil)

      expect(figure_of(page).at_css("img")["alt"]).to eq("")
    end

    it "carries no url, file name or file size for the reader" do
      page, = reader_page_with

      expect(figure_of(page).to_html).not_to match(/url=|filename|filesize|upload|file\.jpg/)
    end
  end

  %w[waiting processing].each do |state|
    describe "one that is #{state}" do
      it "says the image is being prepared and requests no image" do
        page, = reader_page_with(state:)

        expect(figure_of(page).text).to include(I18n.t("stored_files.stored_file.preparing"))
        expect(figure_of(page).at_css("img")).to be_nil
      end

      it "still shows the caption" do
        page, = reader_page_with(state:)

        expect(figure_of(page).at_css("figcaption").text).to eq("Sales by quarter")
      end
    end
  end

  describe "one that failed" do
    it "says the file could not be kept in words for a reader, requests no image and shows no failure code" do
      page, = reader_page_with(state: "failed")

      expect(figure_of(page).text).to include(I18n.t("stored_files.stored_file.failed"))
      expect(figure_of(page).at_css("img")).to be_nil
      expect(figure_of(page).text).not_to include("not_allowed")
    end
  end
end
