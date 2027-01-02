require "rails_helper"

# User::Avatar's examples. A concern trait is not instantiated, so its
# examples describe the model; this file is scoped by directory to the trait.
RSpec.describe User, type: :model do
  describe "avatar_source validation" do
    it "allows 'upload' as avatar_source" do
      user = build(:user, avatar_source: "upload")
      user.valid?
      expect(user.errors[:avatar_source]).to be_empty
    end

    it "allows 'gravatar' as avatar_source" do
      user = build(:user, avatar_source: "gravatar")
      user.valid?
      expect(user.errors[:avatar_source]).to be_empty
    end

    it "allows 'initials' as avatar_source" do
      user = build(:user, avatar_source: "initials")
      user.valid?
      expect(user.errors[:avatar_source]).to be_empty
    end

    it "rejects invalid avatar_source" do
      user = build(:user, avatar_source: "invalid")
      expect(user).not_to be_valid
      expect(user.errors[:avatar_source]).to be_present
    end
  end

  describe "#gravatar_url" do
    it "generates a SHA256-based Gravatar URL" do
      user = build(:user, email_address: "test@example.com")
      hash = Digest::SHA256.hexdigest("test@example.com")
      expect(user.gravatar_url).to eq("https://www.gravatar.com/avatar/#{hash}?s=128&d=404")
    end

    it "accepts a custom size" do
      user = build(:user, email_address: "test@example.com")
      expect(user.gravatar_url(size: 64)).to include("s=64")
    end

    it "normalizes email before hashing" do
      user = build(:user, email_address: "Test@Example.COM")
      hash = Digest::SHA256.hexdigest("test@example.com")
      expect(user.gravatar_url).to include(hash)
    end

    it "returns nil when email is blank" do
      user = build(:user)
      allow(user).to receive(:email_address).and_return(nil)
      expect(user.gravatar_url).to be_nil
    end
  end

  describe "avatar_original" do
    it "supports avatar_original attachment" do
      user = create(:user)
      user.avatar_original.attach(
        io: File.open(Rails.root.join("spec/fixtures/files/avatar.png")),
        filename: "original.png",
        content_type: "image/png"
      )
      expect(user.avatar_original).to be_attached
    end
  end

  describe "avatar_original attachment" do
    it "rejects non-image content types" do
      user = create(:user)
      user.avatar_original.attach(
        io: StringIO.new("not an image"),
        filename: "doc.pdf",
        content_type: "application/pdf"
      )
      expect(user).not_to be_valid
      expect(user.errors[:avatar_original]).to be_present
    end

    it "rejects files over 10MB" do
      user = create(:user)
      user.avatar_original.attach(
        io: StringIO.new("x" * 11.megabytes),
        filename: "huge.png",
        content_type: "image/png"
      )
      expect(user).not_to be_valid
      expect(user.errors[:avatar_original]).to be_present
    end
  end

  describe "#available_avatar_sources" do
    it "always includes upload" do
      user = create(:user)
      expect(user.available_avatar_sources).to include("upload")
    end

    it "always includes initials" do
      user = create(:user)
      expect(user.available_avatar_sources).to include("initials")
    end

    it "always includes gravatar, without knowing whether the person has one" do
      user = create(:user, has_gravatar: false)
      expect(user.available_avatar_sources).to include("gravatar")
    end
  end

  describe "the avatar others see" do
    include ActiveJob::TestHelper
    include StoredFileFixtures

    def sample(extension) = { io: file_fixture("hotcell/sample.#{extension}").open, filename: "sample.#{extension}" }

    def plain_png = Vips::Image.black(8, 8).write_to_buffer(".png", strip: true)

    def clean?(attached) = StoredFile::Cleaning.metadata_free?(attached.download, attached.content_type)

    # HEIC/HEIF (the iPhone default) and AVIF are accepted: they load under Vips.block_untrusted(true).
    it "takes every image type, and keeps each as a clean PNG or JPEG" do
      user = create(:user)

      kept = %w[png jpg gif webp heic heif avif].reject do |extension|
        user.avatar.attach(**sample(extension))
        clean?(user.reload.avatar)
      end

      expect(kept).to eq([])
    end

    it "keeps no name its file came with" do
      user = create(:user)

      user.avatar.attach(io: StringIO.new(fixture_bytes("gps.jpg")), filename: "sam-at-home.jpg")

      expect(user.reload.avatar.filename.to_s).to eq("avatar.jpg")
    end

    it "keeps a WebKit crop's pixels without the EXIF it writes, even while the cleaner is away" do
      user = create(:user)
      exif = "MM\0*\0\0\0\x08\0\0\0\0\0\0"
      webkit = plain_png.insert(33, [ exif.bytesize ].pack("N") + "eXIf" + exif + [ Zlib.crc32("eXIf" + exif) ].pack("N"))
      allow(StoredFile::Cleaning).to receive(:clean_image).and_raise(HotCell::TransientFailure, "restarting")

      user.avatar.attach(io: StringIO.new(webkit), filename: "cropped-avatar.png")

      expect(user.reload.avatar.download).to eq(plain_png)
    end

    it "turns a PNG upright when its EXIF says it lies on its side" do
      user = create(:user)
      exif = "MM\0*\0\0\0\x08\0\1\x01\x12\0\3\0\0\0\1\0\6\0\0\0\0\0\0".b
      sideways = Vips::Image.black(40, 20).write_to_buffer(".png", strip: true).insert(33, [ exif.bytesize ].pack("N") + "eXIf" + exif + [ Zlib.crc32("eXIf" + exif) ].pack("N"))

      user.avatar.attach(io: StringIO.new(sideways), filename: "me.png")

      kept = Vips::Image.new_from_buffer(user.reload.avatar.download, "")
      expect([ kept.width, kept.height ]).to eq([ 20, 40 ])
    end

    it "keeps the earlier avatar when a PNG claims more pixels than the app takes" do
      user = create(:user, :with_avatar)
      earlier = user.avatar.blob
      huge = [ 30_000, 30_000, 1, 0, 0, 0, 0 ].pack("NNCCCCC")
      bytes = plain_png.tap { |png| png[8, 25] = [ 13 ].pack("N") + "IHDR" + huge + [ Zlib.crc32("IHDR" + huge) ].pack("N") }

      user.avatar.attach(io: StringIO.new(bytes), filename: "me.png")

      expect(user.errors.details[:avatar]).to eq([ { error: :not_cleaned } ])
      expect(user.reload.avatar.blob).to eq(earlier)
    end

    it "keeps a drawn PNG's pixels without the image tools" do
      user = create(:user)
      drawn = plain_png
      allow(StoredFile::Cleaning).to receive(:clean_image).and_call_original

      user.avatar.attach(io: StringIO.new(drawn), filename: "cropped-avatar.png")

      expect(user.reload.avatar.download).to eq(drawn)
      expect(StoredFile::Cleaning).not_to have_received(:clean_image)
    end

    it "is cleaned for a new user, and from a file, a path or a stored blob" do
      path = file_fixture("stored_files/gps.jpg")
      blob = ActiveStorage::Blob.create_and_upload!(io: path.open, filename: "gps.jpg")
      new_user = build(:user, avatar: { io: path.open, filename: "gps.jpg" })
      new_user.save!

      avatars = [ path.open, path, blob, blob.signed_id ].map { |given| create(:user).tap { |user| user.avatar.attach(given) }.reload.avatar }

      expect([ new_user.reload.avatar, *avatars ].map { clean?(it) }).to all(be(true))
    end

    it "is cleaned by saving it again, when it was kept raw before, and the raw file goes" do
      user = create(:user)
      raw = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(fixture_bytes("gps.jpg")), filename: "gps.jpg")
      ActiveStorage::Attachment.insert!({ name: "avatar", record_type: "User", record_id: user.id, blob_id: raw.id })

      perform_enqueued_jobs(only: ActiveStorage::PurgeJob) { user.reload.update!(avatar: user.avatar.blob) }

      expect(clean?(user.reload.avatar)).to be(true)
      expect(ActiveStorage::Blob.exists?(raw.id)).to be(false)
    end

    it "takes an uploaded file given as a hash's io, whether it is a PNG or a photo" do
      kept = [ "hotcell/sample.png", "stored_files/gps.jpg" ].map do |name|
        upload = ActionDispatch::Http::UploadedFile.new(tempfile: file_fixture(name).open("rb"), filename: "me", type: "image/png")
        create(:user).tap { |user| user.update!(avatar: { io: upload, filename: "me" }) }.reload.avatar
      end

      expect(kept.map { clean?(it) }).to eq([ true, true ])
    end

    it "is removed by nil, as before" do
      user = create(:user, :with_avatar)

      user.update!(avatar: nil)

      expect(user.reload.avatar).not_to be_attached
    end

    it "refuses what isn't an image, whatever it is called, and stores nothing even unvalidated" do
      user = create(:user)

      user.avatar = { io: StringIO.new(fixture_bytes("sample.pdf")), filename: "me.png", content_type: "image/png" }

      expect(user).not_to be_valid
      expect(user.errors.details[:avatar]).to eq([ { error: :invalid } ])
      user.save!(validate: false)
      expect(user.reload.avatar).not_to be_attached
    end

    it "refuses a file of 5 MB or more before reading its picture" do
      user = create(:user)
      allow(StoredFile::Cleaning).to receive(:clean_image).and_call_original

      user.avatar.attach(io: StringIO.new("x" * 5.megabytes), filename: "big.png", content_type: "image/png")

      expect(user).not_to be_valid
      expect(user.errors.details[:avatar]).to eq([ { error: :less_than, count: "5 MB" } ])
      expect(StoredFile::Cleaning).not_to have_received(:clean_image)
    end

    it "refuses a picture while the cleaner is away, rather than keep it as it came" do
      user = create(:user)
      allow(StoredFile::Cleaning).to receive(:clean_image).and_raise(HotCell::TransientFailure, "restarting")

      user.avatar.attach(**sample("jpg"))

      expect(user.errors.details[:avatar]).to eq([ { error: :not_cleaned } ])
      expect(user.reload.avatar).not_to be_attached
    end

    it "takes another picture after a refusal, and forgets the refusal on a reload" do
      user = create(:user)
      user.avatar = { io: StringIO.new("words"), filename: "me.png" }
      expect(user).not_to be_valid

      expect(user.reload).to be_valid
      user.avatar = { io: StringIO.new("words"), filename: "me.png" }
      user.avatar = sample("jpg")
      expect(user).to be_valid
    end
  end

  describe "Gravatar check callbacks" do
    def new_address = "new-#{SecureRandom.hex(4)}@example.com"

    it "does not ask about a new account, whose picture is its initials" do
      expect { create(:user) }.not_to have_enqueued_job(CheckGravatarJob)
    end

    it "asks when the person chooses Gravatar" do
      user = create(:user)

      expect { user.update!(avatar_source: "gravatar") }.to have_enqueued_job(CheckGravatarJob).with(user).once
    end

    it "does not ask when the choice of Gravatar rolls back" do
      allow(CheckGravatarJob).to receive(:enqueue_after_transaction_commit).and_return(false)
      user = create(:user)

      expect {
        User.transaction do
          user.update!(avatar_source: "gravatar")
          raise ActiveRecord::Rollback
        end
      }.not_to have_enqueued_job(CheckGravatarJob)
    end

    it "does not ask when the person chooses another picture" do
      user = create(:user, avatar_source: "gravatar")

      expect { user.update!(avatar_source: "initials") }.not_to have_enqueued_job(CheckGravatarJob)
    end

    it "asks about a new address when Gravatar is the chosen picture" do
      user = create(:user, avatar_source: "gravatar")

      expect { user.update!(email_address: new_address) }.to have_enqueued_job(CheckGravatarJob).with(user).once
    end

    it "does not ask about a new address when another picture is chosen" do
      user = create(:user, :with_gravatar)

      expect { user.update!(email_address: new_address) }.not_to have_enqueued_job(CheckGravatarJob)
    end

    it "does not ask when neither the picture nor the address changes" do
      user = create(:user, avatar_source: "gravatar")

      expect { user.update!(first_name: "Updated") }.not_to have_enqueued_job(CheckGravatarJob)
    end

    it "forgets the old address's Gravatar answer in the save that changes the address" do
      user = create(:user, :with_gravatar)

      user.update!(email_address: "new-#{SecureRandom.hex(4)}@example.com")

      expect(user.reload.has_gravatar).to be false
    end

    it "keeps the Gravatar answer when something other than the address changes" do
      user = create(:user, :with_gravatar)

      user.update!(first_name: "Updated")

      expect(user.reload.has_gravatar).to be true
    end
  end

  describe "primary_color" do
    it "defaults to 210" do
      user = create(:user)
      expect(user.primary_color).to eq(210)
    end

    it "validates inclusion in 0..360" do
      user = build(:user, primary_color: 180)
      expect(user).to be_valid

      user.primary_color = -1
      expect(user).not_to be_valid

      user.primary_color = 361
      expect(user).not_to be_valid
    end

    it "allows nil" do
      user = build(:user, primary_color: nil)
      expect(user).to be_valid
    end
  end
end
