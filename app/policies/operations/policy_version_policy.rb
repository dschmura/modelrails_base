module Operations
  class PolicyVersionPolicy < BasePolicy
    def create?  = operator?
    def update?  = false
    def destroy? = false
  end
end
