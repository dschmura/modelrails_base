# frozen_string_literal: true

# The stored files fixtures' bytes, shared by the cleaning and processing specs.
module StoredFileFixtures
  def fixture_bytes(name) = File.binread(Rails.root.join("spec/fixtures/files/stored_files", name))
end
