require "rails_helper"

# The details operation through a real Hot Cell spawned as its own process, as spec/config/hot_cell_active_storage_spec.rb does.
RSpec.describe "Stored file details through a Hot Cell" do
  include HotCellProcess

  def extract(name)
    File.open(Rails.root.join("spec/fixtures/files/stored_files", name), "rb") { |io| StoredFile::Details.extract(io, filename: name) }
  end

  before(:all) do
    @saved_root = HotCell.root
    @root = Dir.mktmpdir("hotcell", "/tmp")
    @pid = spawn_cell(@root)
    HotCell.root = @root
  end

  after(:all) do
    HotCell.root = @saved_root
    stop_cell(@pid)
    FileUtils.rm_rf(@root) if @root
  end

  it "reads a photo's details in the cell, and never its camera" do
    performed = []
    subscriber = ActiveSupport::Notifications.subscribe("perform.hot_cell") { |*, payload| performed << payload[:operation] }

    details = extract("details.jpg")

    ActiveSupport::Notifications.unsubscribe(subscriber)
    expect(performed).to eq([ "stored_files.details.exiftool" ])
    expect(details).to include("taken_at" => "2024-06-15T14:30:00+02:00", "title" => "Harbour at dusk", "gps_latitude" => 12.5)
    expect(details.values.flatten.map(&:to_s)).not_to include("TestCam", "SN-0001")
  end

  it "refuses every payload option, so a client cannot choose exiftool's arguments" do
    target = File.join(@root, "written")
    File.open(Rails.root.join("spec/fixtures/files/stored_files/details.jpg"), "rb") do |source|
      [ [ "o", target ], [ "w", target ], [ "if", "1" ], [ "tagsFromFile", "x" ], [ "-o", target ] ].each do |option|
        expect { StoredFiles::HotCell::Details::Exiftool.perform_in_hotcell([ source ], [], tags: option) }.to raise_error(HotCell::PermanentFailure)
      end
    end
    expect(Dir.children(@root).grep(/written/)).to eq([])
  end
end
