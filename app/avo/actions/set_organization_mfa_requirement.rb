# frozen_string_literal: true

class Avo::Actions::ToggleOrganizationMfaRequirement < Avo::Actions::ApplicationAction
  self.name = "Toggle Organization MFA Requirement"
  self.visible = lambda {
    current_user.team_member?("rubygems-org") && view == :show
  }
  self.message = lambda {
    "Are you sure you would like to turn #{record.mfa_required? ? 'off' : 'on'} " \
      "the MFA requirement for organization '#{record.handle}'?"
  }
  self.confirm_button_label = "Toggle MFA Requirement"

  class ActionHandler < Avo::Actions::ActionHandler
    def handle_record(organization)
      organization.admin_set_mfa_required!(!organization.mfa_required?)
    end
  end
end
