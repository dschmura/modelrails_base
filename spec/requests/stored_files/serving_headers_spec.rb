require "rails_helper"

RSpec.describe "Stored file serving headers", type: :request do
  include StoredFileFixtures

  def svg = %(<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>)

  def serving_actions
    Rails.application.routes.routes.filter_map do |route|
      controller = route.defaults[:controller]
      "#{controller}##{route.defaults[:action]}" if controller.to_s.match?(%r{\Astored_files(/|\z)})
    end.uniq
  end

  # A new serving action has no branch here, so the examples below fail until it is classified.
  def path_for(action, stored_file)
    signed_id = stored_file.signed_id(purpose: :stored_file)
    case action
    when "stored_files#show" then stored_file_path(signed_id)
    when "stored_files/originals#show" then stored_file_original_path(signed_id)
    when "stored_files/previews#show" then stored_file_preview_path(signed_id)
    else raise "#{action} is a stored-file serving action no one has classified"
    end
  end

  def svg_file_typed(content_type, ready:)
    stored_file = ready_stored_file
    stored_file.file.blob.update!(content_type:)
    stored_file.file.blob.upload(StringIO.new(svg), identify: false)
    stored_file.update_columns(original_content_type: content_type)
    stored_file.original.blob.upload(StringIO.new(StoredFile::Original.encrypt(svg, stored_file_id: stored_file.id)))
    stored_file.update_columns(state: "waiting") unless ready
    stored_file
  end

  def waiting_svg(uploader)
    stored_file = create(:stored_file, state: "waiting", uploader:)
    stored_file.upload.attach(io: StringIO.new(svg), filename: "upload", content_type: "image/jpeg")
    stored_file
  end

  def sends_bytes?(response) = response.body.present?

  it "finds every serving action under the stored files routes" do
    expect(serving_actions).to contain_exactly("stored_files#show", "stored_files/originals#show", "stored_files/previews#show")
  end

  it "refuses an action no one has classified" do
    expect { path_for("stored_files/exports#show", create(:stored_file)) }.to raise_error(/no one has classified/)
  end

  [ "image/svg+xml", "image/svg+xml; charset=utf-8", "IMAGE/SVG+XML", "", nil ].each do |declared|
    it "sandboxes, refuses sniffing of and names every byte of an SVG declared #{declared.inspect}" do
      stored_file = svg_file_typed(declared, ready: true)
      waiting = waiting_svg(stored_file.uploader)
      sign_in(stored_file.uploader)
      checked = serving_actions.map do |action|
        get path_for(action, action.include?("previews") ? waiting : stored_file)
        next unless sends_bytes?(response)

        expect(response.headers["Content-Security-Policy"]).to eq("sandbox"), "#{action} sent an SVG unsandboxed"
        expect(response.headers["X-Content-Type-Options"]).to eq("nosniff"), "#{action} sent an SVG sniffable"
        expect(response.headers["Content-Disposition"]).to be_present, "#{action} sent an SVG with no disposition"
        action
      end

      expect(checked.compact).to include("stored_files#show", "stored_files/originals#show")
    end
  end

  it "never shows an original inline" do
    stored_file = svg_file_typed("image/svg+xml", ready: true)
    sign_in(stored_file.uploader)

    get path_for("stored_files/originals#show", stored_file)

    expect(response.headers["Content-Disposition"]).to start_with("attachment")
  end
end
