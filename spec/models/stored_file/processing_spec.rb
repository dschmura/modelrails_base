require "rails_helper"

RSpec.describe StoredFile do
  def held_by_user_with_limits(limits)
    holder = create(:user)
    allow(holder).to receive(:stored_file_limits).and_return(limits)
    create(:stored_file, uploader: holder, holder: holder)
  end

  describe "#limit_for" do
    it "is the kind's ceiling for a file nobody holds yet" do
      stored_file = create(:stored_file)

      expect(stored_file.limit_for(:size)).to eq(20.megabytes)
    end

    it "is the ceiling of a PDF's own kind" do
      stored_file = create(:stored_file, kind: "pdf")

      expect(stored_file.limit_for(:size)).to eq(50.megabytes)
    end

    it "is the holder's lower limit for that kind" do
      stored_file = held_by_user_with_limits(image: { size: 5.megabytes })

      expect(stored_file.limit_for(:size)).to eq(5.megabytes)
    end

    it "keeps the ceiling when the holder's limit is higher" do
      stored_file = held_by_user_with_limits(image: { size: 100.megabytes })

      expect(stored_file.limit_for(:size)).to eq(20.megabytes)
    end

    it "keeps the ceiling when the holder limits another kind" do
      stored_file = held_by_user_with_limits(pdf: { size: 1.megabyte })

      expect(stored_file.limit_for(:size)).to eq(20.megabytes)
    end
  end
end
