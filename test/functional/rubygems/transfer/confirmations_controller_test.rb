# frozen_string_literal: true

require "test_helper"

class Rubygems::Transfer::ConfirmationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @owner = create(:user)
    @maintainers = create_list(:user, 2)
    @organization = create(:organization)
    @rubygem = create(:rubygem, maintainers: @maintainers)

    @transfer = create(:rubygem_transfer, rubygems: [@rubygem.id], organization: @organization, created_by: @owner)
  end

  test "PATCH /rubygems/:rubygem_id/transfer/confirm" do
    patch confirm_transfer_rubygems_path(as: @owner)

    assert_response :redirect
    assert_redirected_to organization_path(@organization.handle)
    assert_equal flash[:notice], "Successfully transferred 1 gem to #{@organization.name}."
  end

  test "PATCH /rubygems/:rubygem_id/transfer/confirm as an admin inviting an owner is forbidden" do
    @organization.memberships.find_by!(user: @owner).update!(role: :admin)
    invite = @transfer.invites.first
    invite.update!(role: :owner)

    assert_no_difference -> { Membership.where(organization: @organization, user: invite.user).count } do
      patch confirm_transfer_rubygems_path(as: @owner)
    end

    assert_response :unprocessable_content
    assert_select "li", text: "Invites contain a role the transferrer does not have permission to grant"
    assert_predicate @transfer.reload, :failed?
    assert_nil @rubygem.reload.organization
  end

  test "PATCH /rubygems/:rubygem_id/transfer/confirm into an organization that requires MFA without MFA is rejected" do
    @organization.update!(mfa_required: true)
    invite = @transfer.invites.first
    invite.update!(role: :maintainer)
    maintainer_ownerships = Ownership.where(rubygem: @rubygem).pluck(:id, :role)

    assert_no_difference -> { Membership.where(organization: @organization).count } do
      assert_no_enqueued_emails do
        patch confirm_transfer_rubygems_path(as: @owner)
      end
    end

    assert_response :unprocessable_content
    assert_select "li", text: "Created by must have MFA enabled to transfer gems to an organization that requires MFA"
    assert_predicate @transfer.reload, :failed?
    assert_nil @rubygem.reload.organization
    assert_equal maintainer_ownerships, Ownership.where(rubygem: @rubygem).pluck(:id, :role)
  end

  test "PATCH /rubygems/:rubygem_id/transfer/confirm into an organization that requires MFA with MFA" do
    @organization.update!(mfa_required: true)
    @owner.update!(totp_seed: "123abc", mfa_level: :ui_and_api)

    patch confirm_transfer_rubygems_path(as: @owner)

    assert_redirected_to organization_path(@organization.handle)
    assert_equal @organization, @rubygem.reload.organization
  end

  test "PATCH /rubygems/:rubygem_id/transfer/confirm when transfer is invalid" do
    error_message = "Sorry"
    # cause transferring to fail
    RubygemTransfer.any_instance.stubs(:update!).raises(ActiveRecord::ActiveRecordError, error_message)

    patch confirm_transfer_rubygems_path(as: @owner)

    assert_response :unprocessable_content
    assert_equal flash[:error], "Onboarding error: #{error_message}"
  end

  test "PATCH /rubygems/:rubygem_id/transfer/confirm with a different user redirects to start transfer flow" do
    different_user = create(:user)

    patch confirm_transfer_rubygems_path(as: different_user)

    assert_response :redirect
    assert_redirected_to organization_transfer_rubygems_path
  end

  test "GET /rubygems/transfer/confirm redirects when organization is nil" do
    @transfer.update_column(:organization_id, nil)

    get confirm_transfer_rubygems_path(as: @owner)

    assert_response :redirect
    assert_redirected_to organization_transfer_rubygems_path
  end

  test "PATCH /rubygems/transfer/confirm redirects when organization is nil" do
    @transfer.update_column(:organization_id, nil)

    patch confirm_transfer_rubygems_path(as: @owner)

    assert_response :redirect
    assert_redirected_to organization_transfer_rubygems_path
  end

  test "GET /rubygems/transfer/confirm redirects when no rubygems selected" do
    @transfer.update_column(:rubygems, [])

    get confirm_transfer_rubygems_path(as: @owner)

    assert_response :redirect
    assert_redirected_to organization_transfer_rubygems_path
  end

  test "PATCH /rubygems/transfer/confirm with a gem the transferrer only has an unconfirmed ownership of" do
    pending_gem = create(:rubygem)
    pending_ownership = create(:ownership, :unconfirmed, rubygem: pending_gem, user: @owner)
    @transfer.update_column(:rubygems, [@rubygem.id, pending_gem.id])

    assert_no_difference [-> { Membership.count }, -> { Ownership.count }] do
      patch confirm_transfer_rubygems_path(as: @owner)
    end

    assert_response :unprocessable_content
    assert_predicate @transfer.reload, :failed?
    assert_nil pending_gem.reload.organization
    assert_nil @rubygem.reload.organization
    assert_predicate pending_ownership.reload, :unconfirmed?
  end

  test "PATCH /rubygems/transfer/confirm redirects when no rubygems selected" do
    @transfer.update_column(:rubygems, [])

    patch confirm_transfer_rubygems_path(as: @owner)

    assert_response :redirect
    assert_redirected_to organization_transfer_rubygems_path
  end
end
