require "rails_helper"

RSpec.describe "The code of conduct page", type: :request do
  before { enable_code_of_conduct }

  def contact_set_to(contact)
    allow(Rails.configuration.x.operator).to receive(:contact).and_return(contact)
    get code_of_conduct_path
    Nokogiri::HTML(response.body).at_css("main")
  end

  it "is readable without signing in, naming its version" do
    get code_of_conduct_path

    expect(response).to have_http_status(:ok)
    expect(response.body).to include(I18n.t("code_of_conducts.show.version", version: CodeOfConduct::VERSION))
  end

  it "links an email contact" do
    main = contact_set_to("conduct@example.com")

    expect(main.at_css("a[href='mailto:conduct@example.com']").text).to eq("conduct@example.com")
  end

  it "shows a script URL as plain text, never a link" do
    main = contact_set_to("javascript:alert(1)")

    expect(main.text).to include("javascript:alert(1)")
    expect(main.css("a").map { |a| a["href"] }).not_to include(a_string_starting_with("javascript"))
  end

  it "has no contact line without a contact" do
    main = contact_set_to(nil)

    expect(main.text).not_to include(I18n.t("code_of_conducts.show.contact_html", contact: "").strip.delete_suffix("."))
  end
end
