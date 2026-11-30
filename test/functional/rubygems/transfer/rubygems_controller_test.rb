# frozen_string_literal: true

require "test_helper"

class Rubygems::Transfer::RubygemsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = create(:user)
    @organization = create(:organization, owners: [@user])
    @rubygem = create(:rubygem, owners: [@user])
    @rubygem_transfer = create(:rubygem_transfer, organization: @organization, created_by: @user, status: :pending, rubygems: [])
  end

  test "GET /rubygems/transfer/rubygems" do
    get rubygems_transfer_rubygems_path(as: @user)

    assert_response :success
  end

  test "PATCH /rubygems/transfer/rubygems" do
    patch rubygems_transfer_rubygems_path(as: @user), params: { rubygem_transfer: { rubygems: [@rubygem.id] } }

    assert_response :redirect
    assert_redirected_to users_transfer_rubygems_path
    assert_includes @rubygem_transfer.reload.rubygems, @rubygem.id
  end

  test "PATCH /rubygems/transfer/rubygems with unowned gem" do
    other_gem = create(:rubygem)
    patch rubygems_transfer_rubygems_path(as: @user), params: { rubygem_transfer: { rubygems: [other_gem.id] } }

    assert_response :unprocessable_content
  end

  test "PATCH /rubygems/transfer/rubygems with a gem the user only has an unconfirmed ownership of" do
    pending_gem = create(:rubygem)
    create(:ownership, :unconfirmed, rubygem: pending_gem, user: @user)

    patch rubygems_transfer_rubygems_path(as: @user), params: { rubygem_transfer: { rubygems: [pending_gem.id] } }

    assert_response :unprocessable_content
    assert_empty @rubygem_transfer.reload.rubygems
  end
end
