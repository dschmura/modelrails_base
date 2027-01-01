# What a policy can say about this app without anyone typing it in, by the name used in its text.
module PolicyFacts
  def self.current
    {
      "app_name" => I18n.t!("application.name", locale: I18n.default_locale),
      "operator_contact" => Operator.contact
    }
  end
end
