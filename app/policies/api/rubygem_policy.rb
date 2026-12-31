# frozen_string_literal: true

class Api::RubygemPolicy < Api::ApplicationPolicy
  class Scope < Api::ApplicationPolicy::Scope
  end

  alias rubygem record

  def index?
    api_key_scope?(:index_rubygems)
  end

  def create?
    mfa_requirement_satisfied? &&
      api_key_scope?(:push_rubygem)
  end

  def yank?
    user_api_key? &&
      mfa_requirement_satisfied?(rubygem) &&
      api_key_scope?(:yank_rubygem, rubygem)
  end

  def add_owner?
    user_api_key? &&
      mfa_requirement_satisfied?(rubygem) &&
      api_key_scope?(:add_owner, rubygem) &&
      user_authorized?(rubygem, :add_owner?)
  end

  def update_owner?
    user_api_key? &&
      mfa_requirement_satisfied?(rubygem) &&
      api_key_scope?(:update_owner, rubygem) &&
      user_authorized?(rubygem, :update_owner?)
  end

  def remove_owner?
    user_api_key? &&
      mfa_requirement_satisfied?(rubygem) &&
      api_key_scope?(:remove_owner, rubygem) &&
      user_authorized?(rubygem, :remove_owner?)
  end

  def update_staged_publishing?
    return deny(t(:api_key_forbidden)) unless plain_user_key?

    mfa_requirement_satisfied?(rubygem) &&
      api_key_scope?(:approve_rubygem, rubygem)
  end

  def approve_staged_version?
    return deny(t(:api_key_forbidden)) unless plain_user_key?

    mfa_requirement_satisfied?(rubygem) &&
      api_key_scope?(:approve_rubygem, rubygem)
  end

  def download_staged_version?
    return deny(t(:api_key_forbidden)) unless plain_user_key?
    return false unless mfa_requirement_satisfied?(rubygem)
    return true if api_key.scope?(:push_rubygem, rubygem) || api_key.scope?(:approve_rubygem, rubygem)

    deny(t(:api_key_insufficient_scope))
  end

  def configure_trusted_publishers?
    user_api_key? &&
      mfa_requirement_satisfied?(rubygem) &&
      api_key_scope?(:configure_trusted_publishers, rubygem) &&
      user_authorized?(rubygem, :configure_trusted_publishers?)
  end

  private

  def plain_user_key?
    api_key.user? && api_key.oidc_id_token.nil?
  end
end
