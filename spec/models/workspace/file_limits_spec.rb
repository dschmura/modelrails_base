require "rails_helper"

# Workspace::FileLimits' examples; a concern trait is not instantiated, so they describe the model.
RSpec.describe Workspace, type: :model do
  describe "#file_limit" do
    it "answers every ceiling of the app when the workspace sets nothing" do
      workspace = build(:workspace, file_limits: {})

      expect(workspace.file_limit(:image, :size)).to eq(StoredFiles.config.image[:size])
      expect(workspace.file_limit(:image, :pixels)).to eq(StoredFiles.config.image[:pixels])
      expect(workspace.file_limit(:svg, :size)).to eq(StoredFiles.config.svg[:size])
      expect(workspace.file_limit(:pdf, :size)).to eq(StoredFiles.config.pdf[:size])
    end

    it "lowers a ceiling" do
      workspace = build(:workspace, file_limits: { "pdf" => { "size" => 1.megabyte } })

      expect(workspace.file_limit(:pdf, :size)).to eq(1.megabyte)
      expect(workspace.file_limit(:image, :size)).to eq(StoredFiles.config.image[:size])
    end

    it "reads limits saved as JSON, whose keys are strings" do
      workspace = create(:workspace, file_limits: { pdf: { size: 2.megabytes } })

      expect(workspace.reload.file_limit(:pdf, :size)).to eq(2.megabytes)
    end

    it "answers the app's ceiling when a saved value has since fallen above it" do
      ceiling = StoredFiles.config.pdf[:size]
      workspace = build(:workspace, file_limits: { "pdf" => { "size" => ceiling + 1 } })

      expect(workspace.file_limit(:pdf, :size)).to eq(ceiling)
    end

    it "reads limits assigned with symbol keys before they are saved" do
      workspace = build(:workspace, file_limits: { pdf: { size: 2.megabytes }, image: { enabled: false } })

      expect(workspace.file_limit(:pdf, :size)).to eq(2.megabytes)
      expect(workspace.file_limit(:image, :size)).to be(false)
    end

    it "answers the ceiling when a kind's value is not a hash" do
      workspace = build(:workspace, file_limits: { "pdf" => 1 })

      expect(workspace.file_limit(:pdf, :size)).to eq(StoredFiles.config.pdf[:size])
    end

    it "raises for a kind or key the app does not have, since the answer is an integer or false" do
      workspace = build(:workspace, file_limits: {})

      expect { workspace.file_limit(:pdf, :bogus) }.to raise_error(ArgumentError)
      expect { workspace.file_limit(:pdf, :enabled) }.to raise_error(ArgumentError)
      expect { workspace.file_limit(:video, :size) }.to raise_error(ArgumentError)
    end

    it "turns a kind off" do
      workspace = build(:workspace, file_limits: { "pdf" => { "enabled" => false } })

      expect(workspace.file_limit(:pdf, :size)).to be(false)
      expect(workspace.file_limit(:image, :size)).to eq(StoredFiles.config.image[:size])
    end

    it "keeps a kind on when it is switched on explicitly" do
      workspace = build(:workspace, file_limits: { "pdf" => { "enabled" => true } })

      expect(workspace.file_limit(:pdf, :size)).to eq(StoredFiles.config.pdf[:size])
    end
  end

  describe "file_limits validation" do
    it "accepts an empty hash, a lowered value and a kind turned off" do
      workspace = build(:workspace, file_limits: { "image" => { "size" => 1 }, "pdf" => { "enabled" => false } })

      expect(workspace).to be_valid
      expect(build(:workspace, file_limits: {})).to be_valid
    end

    it "lets a workspace saved under a ceiling that has since fallen be renamed" do
      workspace = create(:workspace, file_limits: { "pdf" => { "size" => 1.megabyte } })
      allow(StoredFiles).to receive(:config).and_return(ActiveSupport::OrderedOptions.new.merge(pdf: { size: 500 }))

      workspace.name = "A renamed workspace"

      expect(workspace).to be_valid
      workspace.file_limits = { "pdf" => { "size" => 501 } }
      expect(workspace).not_to be_valid
    end

    it "refuses a value above the app's ceiling" do
      ceiling = StoredFiles.config.pdf[:size]
      workspace = build(:workspace, file_limits: { "pdf" => { "size" => ceiling + 1 } })

      expect(workspace).not_to be_valid
      expect(workspace.errors.details[:file_limits]).to eq([ { error: :above_ceiling, kind: "pdf", key: "size", ceiling: ceiling } ])
    end

    it "refuses a kind the app does not know" do
      workspace = build(:workspace, file_limits: { "video" => { "size" => 1 } })

      expect(workspace).not_to be_valid
      expect(workspace.errors.details[:file_limits]).to eq([ { error: :unknown_kind, kind: "video" } ])
    end

    it "refuses a key the kind does not have" do
      workspace = build(:workspace, file_limits: { "pdf" => { "pixels" => 1 } })

      expect(workspace).not_to be_valid
      expect(workspace.errors.details[:file_limits]).to eq([ { error: :unknown_key, kind: "pdf", key: "pixels" } ])
    end

    it "refuses a value that is not a whole number" do
      workspace = build(:workspace, file_limits: { "pdf" => { "size" => "big" }, "image" => { "size" => 1.5 } })

      expect(workspace).not_to be_valid
      expect(workspace.errors.details[:file_limits]).to eq([
        { error: :not_an_integer, kind: "pdf", key: "size" },
        { error: :not_an_integer, kind: "image", key: "size" }
      ])
    end

    it "refuses a value below 1" do
      workspace = build(:workspace, file_limits: { "pdf" => { "size" => 0 } })

      expect(workspace).not_to be_valid
      expect(workspace.errors.details[:file_limits]).to eq([ { error: :below_minimum, kind: "pdf", key: "size" } ])
    end

    it "refuses an enabled flag that is not true or false" do
      workspace = build(:workspace, file_limits: { "pdf" => { "enabled" => "no" } })

      expect(workspace).not_to be_valid
      expect(workspace.errors.details[:file_limits]).to eq([ { error: :not_a_boolean, kind: "pdf" } ])
    end

    it "refuses limits that are not a hash of hashes" do
      expect(build(:workspace, file_limits: [ 1 ])).not_to be_valid
      expect(build(:workspace, file_limits: { "pdf" => 1 })).not_to be_valid
    end
  end
end
