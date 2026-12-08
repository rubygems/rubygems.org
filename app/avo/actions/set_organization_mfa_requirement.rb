# frozen_string_literal: true

class Avo::Actions::SetOrganizationMfaRequirement < Avo::Actions::ApplicationAction
  CHOICES = { "on" => "Required", "off" => "Not required" }.freeze

  def fields
    field :mfa_required, as: :radio, name: "MFA requirement", required: true, options: CHOICES
    super
  end

  self.name = "Set Organization MFA Requirement"
  self.visible = lambda {
    current_user.team_member?("rubygems-org") && view == :show
  }
  self.message = lambda {
    "Set the MFA requirement for organization '#{record.handle}'. " \
      "It is currently #{record.mfa_required? ? 'required' : 'not required'}."
  }
  self.confirm_button_label = "Set MFA Requirement"

  class ActionHandler < Avo::Actions::ActionHandler
    set_callback :handle, :before do
      error "Choose whether MFA is required" unless CHOICES.key?(fields[:mfa_required])
    end

    def handle_record(organization)
      organization.admin_set_mfa_required!(fields[:mfa_required] == "on")
    end
  end
end
