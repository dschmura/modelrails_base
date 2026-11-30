class AccountCompletionsController < ApplicationController
  skip_account_completion_requirement
  skip_onboarding_requirement

  before_action { redirect_to(after_completion_path) unless Current.user.awaiting_completion? }

  def show
    @user = Current.user
  end

  def update
    @user = Current.user
    if @user.complete_account(**completion_params)
      redirect_to after_completion_path, notice: t(".completed")
    else
      render :show, status: :unprocessable_entity
    end
  end

  private

  def completion_params
    fields = params.expect(user: %i[first_name last_name code_of_conduct])
    { first_name: fields[:first_name], last_name: fields[:last_name], code_of_conduct: fields[:code_of_conduct] || "0" }
  end

  def after_completion_path
    session.delete(:return_to_after_completing) || after_authentication_url
  end
end
