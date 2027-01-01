require "rails_helper"

RSpec.describe FormDraftHelper do
  it "saves on typing, choosing and writing in the rich text editor, and hears how sending went" do
    data = helper.form_draft

    expect(data).to eq(
      controller: "form-draft",
      action: "input->form-draft#save change->form-draft#save lexxy:change->form-draft#save " \
              "turbo:submit-end->form-draft#submitEnd"
    )
  end

  it "takes a name for the draft and how long it lasts" do
    data = helper.form_draft(key: "new_resource:link", expires_in: 1.day)

    expect(data).to include(form_draft_key_value: "new_resource:link", form_draft_expires_in_hours_value: 24)
  end

  it "keeps the form's own controllers, actions and other data" do
    data = helper.form_draft(controller: "quote", action: "quote#check", turbo_frame: "_top")

    expect(data[:controller]).to eq("form-draft quote")
    expect(data[:action]).to end_with("form-draft#submitEnd quote#check")
    expect(data[:turbo_frame]).to eq("_top")
  end
end
