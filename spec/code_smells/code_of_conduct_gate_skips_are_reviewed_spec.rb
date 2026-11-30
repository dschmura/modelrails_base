require "rails_helper"

RSpec.describe "Code smell: every skip of the code of conduct gate is reviewed" do
  def controllers_skipping_the_gate
    root = Rails.root.join("app/controllers")
    skip = /skip_code_of_conduct_requirement|skip_before_action\s+:require_code_of_conduct/

    Dir[root.join("**/*.rb")]
      .reject { |path| path.end_with?("concerns/requires_code_of_conduct.rb") }
      .select { |path| File.read(path).match?(skip) }
      .map { |path| path.delete_prefix("#{root}/") }
  end

  it "is skipped only where reviewed" do
    reviewed = {
      "code_of_conduct_acceptances_controller.rb" => "the agreement page itself",
      "code_of_conducts_controller.rb" => "the public code the agreement page asks them to read",
      "sessions_controller.rb" => "destroy only: signing out instead of agreeing"
    }

    expect(controllers_skipping_the_gate).to match_array(reviewed.keys)
  end

  it "skips sign-out alone in the sessions controller" do
    expect(File.read(Rails.root.join("app/controllers/sessions_controller.rb")))
      .to include("skip_code_of_conduct_requirement only: :destroy")
  end

  it "runs ahead of the onboarding gate, so an account agrees before it onboards" do
    gates = ApplicationController._process_action_callbacks.map(&:filter)

    expect(gates.index(:require_code_of_conduct)).to be < gates.index(:require_onboarding)
  end
end
