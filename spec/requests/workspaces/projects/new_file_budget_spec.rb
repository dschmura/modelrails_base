require "rails_helper"

RSpec.describe "One budget of new stored files per writer, spent by uploads and copies", type: :request do
  include ActiveJob::TestHelper
  include StoredFileFixtures

  def writing_project = create(:project).tap { |project| sign_in(project.created_by) }

  # The test cache keeps nothing, so the budget counts in a store of its own; stubbed after sign-in, so signing in spends nothing.
  def count_new_files_in_memory
    counts = ActiveSupport::Cache::MemoryStore.new
    allow(Rails.cache).to receive(:increment) { |*args, **options| counts.increment(*args, **options) }
    allow(Rails.cache).to receive(:decrement) { |*args, **options| counts.decrement(*args, **options) }
  end

  def upload_into(project)
    post workspace_project_stored_file_uploads_path(project.workspace, project),
         params: { blob: { filename: "chart.jpg", byte_size: 1.kilobyte, checksum: "abc123==", content_type: "image/jpeg" } }
  end

  def ready_elsewhere(project, count)
    holder = create(:resource, project:).resourceable
    Array.new(count) { ready_stored_file(uploader: project.created_by, workspace: project.workspace, holder:) }
  end

  def save_copying(project, stored_files)
    resource = create(:resource, project:, resourceable: create(:document))
    nodes = stored_files.map { |stored_file| %(<action-text-attachment sgid="#{stored_file.attachable_sgid}" content-type="image/jpeg" alt="A chart"></action-text-attachment>) }
    patch workspace_project_resource_path(project.workspace, project, resource), params: { resource: { title: resource.title }, document: { body: nodes.join } }
    resource.resourceable
  end

  def spent_message = I18n.t("activerecord.errors.models.document.attributes.body.new_files_spent")

  it "refuses a save that copies one file after twenty uploads, copying and enqueuing nothing" do
    project = writing_project
    source = ready_elsewhere(project, 1)
    count_new_files_in_memory
    20.times { upload_into(project) }
    expect(response).to have_http_status(:ok)
    clear_enqueued_jobs

    document = save_copying(project, source)

    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.body).to include(spent_message)
    expect(document.stored_files).to be_empty
    expect(StoredFile::ProcessJob).not_to have_been_enqueued
  end

  it "takes the uploads a save's copies leave: after fifteen copies, five uploads and no sixth" do
    project = writing_project
    sources = ready_elsewhere(project, 15)
    document = create(:resource, project:, resourceable: create(:document)).resourceable
    count_new_files_in_memory

    # Saved through write, as the route saves: one request copying many files trips Bullet on a per-copy N+1 left for its own slice.
    document.write(sources.map { |stored_file| %(<action-text-attachment sgid="#{stored_file.attachable_sgid}"></action-text-attachment>) }.join, by: project.created_by, workspace: project.workspace)
    expect(document.stored_files.count).to eq(15)
    5.times { upload_into(project) }
    expect(response).to have_http_status(:ok)
    upload_into(project)

    expect(response).to have_http_status(:too_many_requests)
    expect(response.parsed_body).to eq("error" => I18n.t("direct_uploads.rate_limited"))
  end

  it "gives back a refused save's files, so the last one left can still be copied" do
    project = writing_project
    sources = ready_elsewhere(project, 3)
    refused = create(:resource, project:, resourceable: create(:document)).resourceable
    count_new_files_in_memory
    19.times { upload_into(project) }

    # Through write, as the fifteen-copy save above, for the same Bullet N+1.
    refused.write(sources.take(2).map { |stored_file| %(<action-text-attachment sgid="#{stored_file.attachable_sgid}"></action-text-attachment>) }.join, by: project.created_by, workspace: project.workspace)
    expect(refused.errors.details[:body]).to eq([ { error: :new_files_spent } ])
    saved = save_copying(project, sources.drop(2))

    expect([ refused.stored_files.count, saved.stored_files.count ]).to eq([ 0, 1 ])
  end

  it "frees the budget once three minutes have passed" do
    project = writing_project
    sources = ready_elsewhere(project, 2)
    count_new_files_in_memory
    first_upload = Time.current.change(usec: 0)
    travel_to(first_upload)
    20.times { upload_into(project) }

    travel_to(first_upload + 2.minutes + 59.seconds) { save_copying(project, sources.take(1)) }
    expect(response).to have_http_status(:unprocessable_entity)
    document = travel_to(first_upload + 3.minutes + 1.second) { save_copying(project, sources.drop(1)) }

    expect(document.stored_files.count).to eq(1)
  end

  it "still refuses the twenty-first upload, answering as the upload route always has" do
    project = writing_project
    count_new_files_in_memory

    expect { 20.times { upload_into(project) } }.to change(StoredFile, :count).by(20)
    expect { upload_into(project) }.not_to change(StoredFile, :count)

    expect(response).to have_http_status(:too_many_requests)
    expect(response.parsed_body).to eq("error" => I18n.t("direct_uploads.rate_limited"))
  end
end
