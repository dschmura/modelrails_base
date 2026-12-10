# frozen_string_literal: true

require "rails_helper"

# The editor reads its types and limits from the upload route; see /docs/developer/stored-files.
RSpec.describe "The document editor's upload messages", type: :system do
  def new_document_form
    user = create(:user)
    workspace = user.workspaces.sole
    project = create(:project, workspace: workspace, created_by: user)
    sign_in_via_form(user)
    visit new_workspace_project_resource_path(workspace, project)
    expect(page).to have_css("lexxy-editor [contenteditable='true']")
  end

  def message_region = find("[data-controller~='editor-messages'] [role='status'][aria-live='polite']", visible: :all)

  # Lexxy's toolbar button appends a file input, which is what a person's file picker fills.
  def add_file_through_editor(path)
    find("lexxy-editor button[name='file']").click
    find("lexxy-editor input[type='file']", visible: :all).set(path)
  end

  def file_of(name, bytes)
    path = File.join(Dir.mktmpdir, name)
    File.binwrite(path, "\0" * bytes)
    path
  end

  it "refuses an image over the limit before it uploads, naming the file, its size and the limit" do
    new_document_form
    path = file_of("IMG_1165.jpeg", 21.megabytes)
    expected = I18n.t("stored_files.editor.too_large_image", name: "IMG_1165.jpeg", size: "21 MB", limit: "20 MB")
    uploads = -> { [ StoredFile.count, ActiveStorage::Blob.count ] }
    before = uploads.call

    add_file_through_editor(path)

    expect(message_region).to have_text(expected, exact: true)
    expect(page).to have_no_css("lexxy-editor figure.attachment")
    expect(uploads.call).to eq(before)
  end

  it "refuses a type the project route does not take, and makes nothing" do
    new_document_form
    path = file_of("notes.docx", 1.kilobyte)
    expected = I18n.t("stored_files.editor.type_not_allowed", name: "notes.docx")
    uploads = -> { [ StoredFile.count, ActiveStorage::Blob.count ] }
    before = uploads.call

    add_file_through_editor(path)

    expect(message_region).to have_text(expected, exact: true)
    expect(page).to have_no_css("lexxy-editor figure.attachment")
    expect(uploads.call).to eq(before)
  end

  it "keeps its message region in the page from first render, and a showing message passes AAA in both themes" do
    new_document_form

    expect(message_region.text(:all)).to eq("")

    add_file_through_editor(file_of("notes.docx", 1.kilobyte))
    expect(message_region).to have_text(I18n.t("stored_files.editor.type_not_allowed", name: "notes.docx"))
    expect_aaa_in_both_themes
  end

  it "says an upload the server refused could not be added, and the next successful upload clears it" do
    new_document_form
    # The page's limit was rendered above; lowering the route's afterwards is how the server refuses what the editor let through.
    allow_any_instance_of(Workspaces::Projects::StoredFileUploadsController).to receive(:max_byte_size).and_return(1.kilobyte)
    expected = I18n.t("stored_files.editor.upload_failed", name: "IMG_2001.jpeg")

    add_file_through_editor(file_of("IMG_2001.jpeg", 2.kilobytes))

    expect(message_region).to have_text(expected, exact: true)

    allow_any_instance_of(Workspaces::Projects::StoredFileUploadsController).to receive(:max_byte_size).and_call_original
    add_file_through_editor(Rails.root.join("spec/fixtures/files/avatar.png").to_s)

    expect(page).to have_css("lexxy-editor figure.attachment img")
    expect(message_region.text(:all)).to eq("")
  end
end
