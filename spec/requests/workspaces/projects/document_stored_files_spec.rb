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
    resource.resourceable.update!(body: ActionText::Content.new(ActionController::Base.helpers.content_tag("action-text-attachment", "", saved_node(stored_file, alt:, caption:))))
    sign_in(user)
    [ workspace_project_resource_path(workspace, project, resource), stored_file ]
  end

  # The node as Lexxy saves it once the editor has the file's url, with the filename and size it also sends.
  def saved_node(stored_file, alt:, caption:)
    { sgid: stored_file.attachable_sgid, "content-type": "image/jpeg", url: "#{served_path(stored_file, size: StoredFile::DOCUMENT_SIZE)}", filename: "chart-from-the-field.jpg", filesize: 2048,
      alt:, caption:, width: 800, height: 600 }.compact
  end

  def page = Nokogiri::HTML(response.body)

  def stored_file_in(document, workspace, user, state)
    return ready_stored_file(uploader: user, workspace:, holder: document) if state == "ready"

    create(:stored_file, uploader: user, workspace:, holder: document, state:, failure: ("not_allowed" if state == "failed"))
  end

  def figure = page.at_css("figure.attachment")

  describe "a ready one" do
    it "draws the image from the serving route at the largest sized copy" do
      path, stored_file = reader_page_with

      get path

      expect(figure.at_css("img")["src"]).to eq(served_path(stored_file, size: StoredFile::DOCUMENT_SIZE))
    end

    it "offers the four sized copies, each with its width" do
      path, stored_file = reader_page_with

      get path

      candidates = figure.at_css("img")["srcset"].split(",").map(&:strip)
      expect(candidates).to eq(StoredFile::SIZES.map { |width| "#{served_path(stored_file, size: width)} #{width}w" })
    end

    it "gives the image its dimensions, lazy loading and the writer's alt text" do
      path, stored_file = reader_page_with

      get path

      expect(figure.at_css("img").attributes.transform_values(&:value)).to include(
        "width" => stored_file.width.to_s, "height" => stored_file.height.to_s, "loading" => "lazy", "alt" => "A bar chart", "sizes" => "(min-width: 43rem) 40rem, calc(100vw - 3rem)"
      )
    end

    it "shows the writer's caption under the image" do
      path, = reader_page_with

      get path

      expect(figure.at_css("figcaption").text).to eq("Sales by quarter")
    end

    it "leaves the alt text empty when the writer gave none, never the file name" do
      path, = reader_page_with(alt: nil)

      get path

      expect(figure.at_css("img")["alt"]).to eq("")
    end

    it "carries no url, file name or file size anywhere on the reader's page" do
      path, = reader_page_with

      get path

      expect(page.css("[url], [filename], [filesize]")).to be_empty
      expect(page.text).not_to include("chart-from-the-field")
    end
  end

  %w[waiting processing].each do |state|
    describe "one that is #{state}" do
      it "says the image is being prepared and requests no image" do
        path, = reader_page_with(state:)

      get path

        expect(figure.text).to include(I18n.t("stored_files.stored_file.preparing"))
        expect(figure.at_css("img")).to be_nil
      end

      it "still shows the caption" do
        path, = reader_page_with(state:)

      get path

        expect(figure.at_css("figcaption").text).to eq("Sales by quarter")
      end
    end
  end

  describe "one that failed" do
    it "says the file could not be kept in words for a reader, requests no image and shows no failure code" do
      path, = reader_page_with(state: "failed")

      get path

      expect(figure.text).to include(I18n.t("stored_files.stored_file.failed"))
      expect(figure.at_css("img")).to be_nil
      expect(figure.text).not_to include("not_allowed")
    end
  end
end

RSpec.describe StoredFile, "as a document's attachable", type: :model do
  include StoredFileFixtures

  it "draws nothing of its own in the editor, so Lexxy keeps its image node" do
    expect(create(:stored_file).to_editor_content_attachment_partial_path).to be_nil
  end

  it "hands the editor the ready file's document-sized copy, without its file name or size" do
    stored_file = ready_stored_file(uploader: create(:user))

    attributes = stored_file.to_rich_text_attributes

    expect(attributes[:url]).to eq(Rails.application.routes.url_helpers.stored_file_path(stored_file.signed_id(purpose: :stored_file), size: StoredFile::DOCUMENT_SIZE))
    expect(attributes.keys).not_to include(:filename, :filesize)
  end

  it "hands the editor the uploader's preview while the file is waiting" do
    stored_file = create(:stored_file)

    attributes = stored_file.to_rich_text_attributes

    expect(attributes[:url]).to eq(Rails.application.routes.url_helpers.stored_file_preview_path(stored_file.signed_id(purpose: :stored_file)))
    expect(attributes.keys).not_to include(:filename, :filesize)
  end

  it "names the cleaned file's type when it is known" do
    stored_file = ready_stored_file(uploader: create(:user))

    expect(stored_file.attachable_content_type).to eq("image/jpeg")
  end

  it "names the upload's type while there is no cleaned file" do
    stored_file = create(:stored_file)
    stored_file.upload.attach(io: StringIO.new(fixture_bytes("alpha.png")), filename: "upload", content_type: "image/png")

    expect(stored_file.attachable_content_type).to eq("image/png")
  end

  it "names any image when nothing is attached" do
    expect(create(:stored_file).attachable_content_type).to eq("image/*")
  end
end
