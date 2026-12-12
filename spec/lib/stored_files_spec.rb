require "rails_helper"

RSpec.describe StoredFiles do
  it "reads every file type's limits as positive whole numbers, the size through [:size]" do
    config = described_class.config

    limits = [ config.image[:size], config.image.pixels, config.image.longest_side, config.svg[:size], config.pdf[:size] ]

    expect(limits).to all(be_an(Integer).and(be_positive))
  end

  it "keeps no file type's size above the 50 MB a stored file's upload may be" do
    config = described_class.config

    sizes = [ config.image[:size], config.svg[:size], config.pdf[:size] ]

    expect(sizes).to all(be <= 50.megabytes)
  end

  it "reads the sweep's grace period as a duration" do
    expect(described_class.config.sweep_after).to be_a(ActiveSupport::Duration).and be_positive
  end
end
