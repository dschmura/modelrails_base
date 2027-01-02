# The cookies in config/initializers/biscuit.rb, in words for the people who get them.
module CookieList
  class << self
    def optional? = cookies.each_value.any? { |cookie| optional_cookie?(cookie) }

    def rows
      listed = optional? ? cookies : cookies.except(Biscuit.configuration.cookie_name.to_sym)
      listed.map { |name, cookie| row(name, cookie) }
    end

    private

    def cookies = Rails.application.config.cookie_classification

    def optional_cookie?(cookie) = cookie.fetch(:category) != :necessary

    def row(name, cookie)
      key = "cookies.#{cookie.fetch(:words, name)}"
      {
        "name" => name.to_s,
        "purpose" => word("#{key}.purpose"),
        "lasts" => word("#{key}.lasts", time: length(lasts_of(name, cookie))).upcase_first,
        "refusal" => word(optional_cookie?(cookie) ? "can_refuse" : "#{key}.refusal")
      }
    end

    def lasts_of(name, cookie)
      lasts = cookie.fetch(:lasts) do
        raise ArgumentError, "The cookie #{name} needs lasts: in config/initializers/biscuit.rb, " \
                             "a length such as 1.year, or nil for until the browser closes"
      end
      lasts.is_a?(Proc) ? lasts.call : lasts
    end

    def length(lasts)
      return word("length.browser") unless lasts

      # A calendar year is 365.2425 days.
      days = lasts.in_days.round.clamp(1..)
      days == 365 ? word("length.year") : word("length.days", count: days)
    end

    def word(key, **values) = I18n.t!("cookie_list.#{key}", locale: I18n.default_locale, **values)
  end
end
