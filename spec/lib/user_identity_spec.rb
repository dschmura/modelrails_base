require "rails_helper"

RSpec.describe UserIdentity do
  def build_user
    create(:user, first_name: "Ada", last_name: "Lovelace", primary_color: nil)
  end

  def build_identity
    build_user.identity
  end

  def build_identity_with_image
    create(:user, :with_avatar).identity
  end

  def expected_initials
    "AL"
  end

  it_behaves_like "an identity read surface"

  it "is returned by User#identity" do
    user = build_user

    expect(user.identity).to be_a(described_class)
  end

  describe "attribute mapping" do
    it "maps source to the avatar source" do
      identity = build_identity_with_image

      expect(identity.source).to eq("upload")
    end
  end

  describe "#hue" do
    it "returns primary_color when set" do
      user = build_user
      user.update!(primary_color: 270)

      expect(user.identity.hue).to eq(270)
    end
  end

  describe "#gravatar_url" do
    def user_with(source:, found:)
      create(:user, avatar_source: source, has_gravatar: found)
    end

    it "is nil until the person has chosen Gravatar, even when one was found before" do
      user = user_with(source: "initials", found: true)

      expect(user.identity.gravatar_url).to be_nil
    end

    it "is nil when Gravatar is chosen and none was found" do
      user = user_with(source: "gravatar", found: false)

      expect(user.identity.gravatar_url).to be_nil
    end

    it "gives the address at the requested size when Gravatar is chosen and found" do
      user = user_with(source: "gravatar", found: true)

      expect(user.identity.gravatar_url(size: 64)).to include("s=64")
    end

    it "defaults to size 256" do
      user = user_with(source: "gravatar", found: true)

      expect(user.identity.gravatar_url).to include("s=256")
    end
  end

  describe "#available_sources" do
    it "gives the sources the user offers" do
      user = build_user

      expect(user.identity.available_sources).to eq(user.available_avatar_sources)
    end
  end

  describe "#image_url (source-specific cases)" do
    it "returns the gravatar URL at the requested size when gravatar is available" do
      gravatar_user = create(:user, :with_gravatar)
      gravatar_user.update_columns(avatar_source: "gravatar")

      url = gravatar_user.identity.image_url(size: 64) { raise "resolver must not run for gravatar" }

      expect(url).to include("gravatar.com").and include("s=64")
    end

    it "is nil for a gravatar source that is no longer available (consistency gate)" do
      user = build_user
      user.update_columns(avatar_source: "gravatar", has_gravatar: false)

      expect(user.identity.image_url(size: 64) { raise "resolver must not run" }).to be_nil
    end

    it "is nil for an upload source whose image was purged" do
      user = build_user
      user.update_columns(avatar_source: "upload")

      expect(user.identity.image_url(size: 64) { raise "resolver must not run" }).to be_nil
    end
  end

  describe "#remote_image?" do
    it "is true only for the gravatar source (remote fetches render lazily)" do
      gravatar_user = create(:user, :with_gravatar)
      gravatar_user.update_columns(avatar_source: "gravatar")
      initials_identity = build_identity

      expect(gravatar_user.identity.remote_image?).to be(true)
      expect(initials_identity.remote_image?).to be(false)
    end
  end

  describe "#custom_hue (custom value)" do
    it "returns the custom hue when primary_color differs from the default" do
      user = build_user
      user.update!(primary_color: 270)

      expect(user.identity.custom_hue).to eq(270)
    end
  end
end
