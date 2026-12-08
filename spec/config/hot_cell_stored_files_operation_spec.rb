require "rails_helper"

# The cell's side of the details operation.
RSpec.describe "The stored files details operation" do
  def operation_source = Rails.root.join("hotcell/operations/stored_files.rb").read

  it "reads exactly the tags the app names" do
    cell_tags = operation_source[/TAGS = %w\[(.*?)\]/m, 1].split

    expect(cell_tags).to match_array(StoredFile::Details::TAGS)
  end
end
