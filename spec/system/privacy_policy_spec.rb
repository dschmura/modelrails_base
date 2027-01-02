require "rails_helper"

RSpec.describe "Shortening how long deleted things are kept", type: :system do
  include PrivacyPolicyDocument
  include RetentionPromises

  def publish_time(label)
    visit new_operations_policy_version_path("privacy")
    select label, from: I18n.t("operations.policies.form.kept.label")
    click_button I18n.t("operations.policies.form.publish")
    expect(page).to have_current_path(operations_policies_path)
  end

  def expect_to_read_well
    [ 1400, ResponsiveViewport::PHONE ].each do |width|
      with_viewport(width) do
        expect(page.evaluate_script("document.documentElement.scrollWidth <= document.documentElement.clientWidth")).to be(true)
        expect_aaa_in_both_themes
      end
    end
  end

  it "tells everyone what was deleted before and after, and a workspace's owner what counts now" do
    allow(Rails.configuration.x.code_of_conduct).to receive(:required).and_return(false)
    add_privacy_policy
    deploy_keeping("90")
    owner = add_member(create(:workspace), role: :owner)
    sign_in_via_cookie(create(:user, :operator))

    publish_time(I18n.t("operations.policies.form.kept.after", count: 30))

    visit privacy_policy_path
    expect(page).to have_text(I18n.t("privacy_policy.deleted.body.days", deleted_after: days_in_words(30), changes_kept: PolicyFacts.current["changes_kept"]))
    expect(page).to have_css("[data-kept-longer]", count: 1, text: days_in_words(90))
    expect_to_read_well

    sign_in_via_cookie(owner.user)
    visit edit_workspace_settings_path(owner.workspace)
    expect(page).to have_css("#settings-storage", text: I18n.t("workspaces.settings.edit.storage.deleted_frees", count: 30))
  end
end
