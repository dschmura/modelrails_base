# A short privacy policy in place of the app's, whose own list can be anything.
module PrivacyPolicyDocument
  def add_privacy_policy
    allow(PolicyDocument).to receive(:all).and_wrap_original do |all, **options|
      all.call(**options).reject { it.key == "privacy" } + [ PolicyDocument.new("privacy", privacy_description) ]
    end
  end

  def deploy_keeping(value) = stub_const("ENV", ENV.to_h.merge("DELETED_RETENTION_DAYS" => value))

  private

  def privacy_description
    { "title" => "privacy_policy.title", "sections" => {
      "deleted" => { "heading" => "privacy_policy.deleted.heading", "setting" => "deleted_after",
                     "paragraphs" => [ { "deleted_after" => "privacy_policy.deleted.body" } ] },
      "backups" => { "heading" => "privacy_policy.backups.heading", "needs" => "backups_kept",
                     "paragraphs" => [ { "backups_kept" => "privacy_policy.backups.body" } ] }
    } }
  end
end
