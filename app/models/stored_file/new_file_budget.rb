class StoredFile < ApplicationRecord
  # The new stored files one writer may make in a window: an upload spends one, a document save one per copy. See /docs/developer/stored-files.
  module NewFileBudget
    LIMIT = 20
    WINDOW = 3.minutes
    # The upload route's rate_limit counts under this scope, so its key is the one spend uses.
    SCOPE = "new-stored-files"

    # One atomic increment takes the files, and a spend that goes over gives them back, so two saves never both take the last ones.
    def self.spend(user, count)
      return true if count.zero?

      key = key_for(user)
      return true if Rails.cache.increment(key, count, expires_in: WINDOW).to_i <= LIMIT

      Rails.cache.decrement(key, count, expires_in: WINDOW)
      false
    end

    # The key Rails' rate_limit builds from a scope and the user's id.
    def self.key_for(user) = [ "rate-limit", SCOPE, user.id ].join(":")
  end
end
