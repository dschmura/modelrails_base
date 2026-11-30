require "rails_helper"

RSpec.describe CodeOfConduct do
  describe ".enabled?" do
    it "follows the CODE_OF_CONDUCT switch" do
      expect(described_class.enabled?).to be(false)

      enable_code_of_conduct

      expect(described_class.enabled?).to be(true)
    end
  end

  describe ".contact_href" do
    def contact_href_for(contact)
      allow(Rails.configuration.x.operator).to receive(:contact).and_return(contact)
      described_class.contact_href
    end

    it "mails an email address" do
      expect(contact_href_for("conduct@example.com")).to eq("mailto:conduct@example.com")
    end

    it "links a web address" do
      expect(contact_href_for("https://example.com/report")).to eq("https://example.com/report")
    end

    it "links nothing else, a script URL included" do
      expect(contact_href_for("javascript:alert(1)")).to be_nil
      expect(contact_href_for("Ask any workspace owner")).to be_nil
    end

    it "is nil without a contact" do
      expect(contact_href_for(nil)).to be_nil
      expect(described_class.contact).to be_nil
    end
  end
end
