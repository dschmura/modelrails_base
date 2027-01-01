require "rails_helper"
require "rake"

RSpec.describe "users:recheck_gravatars" do
  before(:all) { RakeTasks.load_once }

  it "checks again each user who chose Gravatar and is marked as having none" do
    first, second = create_list(:user, 2, avatar_source: "gravatar")
    create(:user, :with_gravatar, avatar_source: "gravatar")

    expect { RakeTasks.invoke("users:recheck_gravatars") }
      .to have_enqueued_job(CheckGravatarJob).exactly(2).times
      .and have_enqueued_job(CheckGravatarJob).with(first).once
      .and have_enqueued_job(CheckGravatarJob).with(second).once
      .and output("Queued a Gravatar check for 2 users.\n").to_stdout
  end

  it "leaves out users whose picture is not Gravatar" do
    create(:user)

    expect { RakeTasks.invoke("users:recheck_gravatars") }
      .to have_enqueued_job(CheckGravatarJob).exactly(0).times
      .and output("Queued a Gravatar check for 0 users.\n").to_stdout
  end
end
