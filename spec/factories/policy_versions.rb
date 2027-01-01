FactoryBot.define do
  factory :policy_version do
    policy { "code_of_conduct" }
    number { 1 }
    sections do
      [ { "key" => "about", "heading" => "About", "choice" => "standard",
          "included" => true, "source" => "<p>Be kind.</p>", "html" => "<p>Be kind.</p>" } ]
    end
    published_at { Time.current }
    agreement_since { published_at }
  end
end
