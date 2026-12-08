require "rails_helper"
require "hot_cell/server"

# The cell's side of the details operation, run in this process with exiftool's output stubbed at the tool boundary.
RSpec.describe "The stored files details operation" do
  def operation_source = Rails.root.join("hotcell/operations/stored_files.rb").read

  def operation
    require Rails.root.join("hotcell/operations/stored_files.rb").to_s
    StoredFilesDetailsExiftool
  end

  def run_with_output(output)
    instance = operation.new
    allow(instance).to receive(:run_tool).and_return(HotCell::Operation::ToolResult.new(instance_double(Process::Status, success?: true, exitstatus: 0), output, ""))
    File.open(Rails.root.join("spec/fixtures/files/stored_files/details.jpg"), "rb") do |file|
      instance.perform([ instance_double(HotCell::Descriptor, fd_path: file.path, to_io: file) ], [])
    end
  end

  it "reads exactly the tags the app names" do
    cell_tags = operation_source[/TAGS = %w\[(.*?)\]/m, 1].split

    expect(cell_tags).to match_array(StoredFile::Details::TAGS)
  end

  it "answers unreadable input, not a crash, when exiftool prints an empty list" do
    expect { run_with_output("[]") }.to raise_error(HotCell::UnreadableInput)
  end

  it "answers the first object without its source path" do
    expect(run_with_output('[{"SourceFile": "/dev/fd/3", "File:ImageWidth": 5}]')).to eq("File:ImageWidth" => 5)
  end
end
