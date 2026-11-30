require "rails_helper"

RSpec.describe "Code smell: account completion is required" do
  root = Rails.root.join("app/controllers")

  allowed = {
    "account_completions_controller.rb" => "the step itself",
    "sessions_controller.rb" => "destroy only: signing out instead",
    "code_of_conducts_controller.rb" => "the code the step asks them to read"
  }

  it "is skipped only where reviewed" do
    skip = /skip_account_completion_requirement|skip_before_action\s+:require_completed_account/
    skipping = Dir[root.join("**/*.rb")].reject { |path| path.end_with?("concerns/requires_completed_account.rb") }
                                         .select { |path| File.read(path).match?(skip) }

    expect(skipping.map { |path| path.delete_prefix("#{root}/") }).to match_array(allowed.keys)
  end

  it "skips sign-out alone in the sessions controller" do
    expect(File.read(root.join("sessions_controller.rb"))).to include("skip_account_completion_requirement only: :destroy")
  end

  it "runs ahead of the onboarding gate, so an account completes itself before it onboards" do
    gates = ApplicationController._process_action_callbacks.map(&:filter)

    expect(gates.index(:require_completed_account)).to be < gates.index(:require_onboarding)
  end
end
