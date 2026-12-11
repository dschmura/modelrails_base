module Workspaces
  class SettingsController < ApplicationController
    include WorkspaceScoped

    helper_method :file_limit_kinds

    def edit
      authorize @workspace, policy_class: Workspaces::SettingsPolicy
    end

    def update
      authorize @workspace, policy_class: Workspaces::SettingsPolicy
      @workspace.assign_attributes(settings_params)
      @workspace.file_limits = file_limits_from_form if params.dig(:workspace, :file_limits)
      if @workspace.save
        redirect_to edit_workspace_settings_path(@workspace), notice: t(".success")
      else
        render :edit, status: :unprocessable_entity
      end
    end

    private

    def settings_params
      params.require(:workspace).permit(:max_members, :max_projects, :join_policy)
    end

    def file_limit_kinds
      StoredFiles.config.select { |_, ceilings| ceilings.is_a?(Hash) }.keys.map(&:to_s)
    end

    # The form's megabytes become bytes; an empty field or a switched-on kind removes its key rather than storing a blank.
    def file_limits_from_form
      submitted = params.require(:workspace).require(:file_limits).permit(file_limit_kinds.index_with { [ :enabled, :size_mb ] })
      limits = @workspace.file_limits.deep_dup
      submitted.each do |kind, fields|
        own = limits.fetch(kind, {})
        own_setting(own, "enabled", false) if fields[:enabled] == "0"
        own.delete("enabled") if fields[:enabled] == "1"
        own_setting(own, "size", megabytes_to_bytes(fields[:size_mb])) if fields.key?(:size_mb)
        own.empty? ? limits.delete(kind) : limits[kind] = own
      end
      limits
    end

    def own_setting(own, key, value)
      value.nil? ? own.delete(key) : own[key] = value
    end

    def megabytes_to_bytes(text)
      return if text.blank?

      megabytes = BigDecimal(text.strip, exception: false)
      megabytes&.finite? ? (megabytes * 1.megabyte).round : text
    end
  end
end
