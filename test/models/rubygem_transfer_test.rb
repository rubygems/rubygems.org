# frozen_string_literal: true

require "test_helper"

class RubygemTransferTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper

  setup do
    @owner = create(:user)
    @rubygem = create(:rubygem)
    @organization = create(:organization)
    @transfer = create(:rubygem_transfer, created_by: @owner, rubygems: [@rubygem.id], organization: @organization)
  end

  test "record errors when transfer fails" do
    @transfer.stubs(:transaction).raises(ActiveRecord::ActiveRecordError, "ActiveRecord error")

    assert_raises(ActiveRecord::ActiveRecordError) do
      @transfer.transfer!
    end

    assert_predicate @transfer, :failed?
    assert_predicate @transfer.error, :present?
    assert_nil @rubygem.reload.organization
  end

  test "does not transfer into an organization that requires MFA when the transferrer has no MFA" do
    @organization.update!(mfa_required: true)
    owner_ownership = Ownership.find_by!(rubygem: @rubygem, user: @owner)

    assert_no_enqueued_emails do
      assert_raises(ActiveRecord::RecordInvalid) { @transfer.transfer! }
    end

    assert_predicate @transfer.reload, :failed?
    assert_nil @rubygem.reload.organization
    assert Ownership.exists?(owner_ownership.id)
    assert_includes @transfer.errors.full_messages,
      "Created by must have MFA enabled to transfer gems to an organization that requires MFA"
  end

  test "transfers into an organization that requires MFA when the transferrer has MFA" do
    @organization.update!(mfa_required: true)
    @owner.update!(totp_seed: "123abc", mfa_level: :ui_and_api)

    @transfer.transfer!

    assert_predicate @transfer.reload, :completed?
    assert_equal @organization, @rubygem.reload.organization
  end

  test "removing previous owners from the rubygem" do
    @transfer.transfer!

    assert_empty Ownership.where(rubygem: @rubygem)
  end

  test "not removing owners who are given the outside contributor role" do
    user = create(:user)
    create(:ownership, rubygem: @rubygem, user: user, role: :owner)

    @transfer.invites.create!(user: user, invitable: @transfer, role: :outside_contributor)
    @transfer.transfer!

    assert_includes @rubygem.reload.owners, user
  end

  test "updating invites when rubygems change" do
    maintainer = create(:user)
    other_rubygem = create(:rubygem, owners: [@owner], maintainers: [maintainer])

    assert_empty @transfer.invites

    @transfer.rubygems = [other_rubygem.id]
    @transfer.save

    assert_includes @transfer.invites.map(&:user), maintainer
  end

  test "invites a shared owner once when several selected gems list them" do
    co_owner = create(:user)
    first_gem = create(:rubygem, owners: [@owner, co_owner])
    second_gem = create(:rubygem, owners: [@owner, co_owner])

    @transfer.rubygems = [first_gem.id, second_gem.id]
    @transfer.save!

    assert_equal [co_owner], @transfer.invites.map(&:user)
  end

  test "validates rubygem ownership before transfer" do
    non_owner = create(:user)
    @transfer.created_by = non_owner

    refute_predicate @transfer, :valid?
    assert_includes @transfer.errors[:created_by], "must be an owner of the #{@rubygem.name} gem"
    assert_includes @transfer.errors[:created_by], "does not have permission to transfer gems to this organization"
  end

  test "sets the organization for each rubygem" do
    @transfer.transfer!

    assert_equal @organization, @rubygem.reload.organization
  end

  test "creating memberships from invites" do
    invites = build_list(:organization_invite, 2, invitable: @transfer, role: :owner)
    @transfer.invites << invites
    @transfer.transfer!

    invites.each do |invite|
      assert Membership.exists?(user: invite.user, organization: @organization, role: invite.role)
    end
  end

  test "not creating a membership with a role the transferrer cannot grant" do
    @organization.memberships.find_by!(user: @owner).update!(role: :admin)
    invite = build(:organization_invite, invitable: @transfer, role: :owner)
    @transfer.invites << invite

    assert_raises ActiveRecord::RecordInvalid do
      @transfer.transfer!
    end

    refute Membership.exists?(user: invite.user, organization: @organization)
    assert_nil @rubygem.reload.organization
  end

  test "admin creating memberships with roles they can grant" do
    @organization.memberships.find_by!(user: @owner).update!(role: :admin)
    invites = %i[admin maintainer].map do |role|
      build(:organization_invite, invitable: @transfer, role: role)
    end
    @transfer.invites << invites

    @transfer.transfer!

    invites.each do |invite|
      assert Membership.exists?(user: invite.user, organization: @organization, role: invite.role)
    end
    assert_equal @organization, @rubygem.reload.organization
  end

  test "not creating memberships for invites without a specified role" do
    invites = build_list(:organization_invite, 2, invitable: @transfer, role: nil)
    @transfer.invites << invites
    @transfer.transfer!

    invites.each do |invite|
      refute Membership.exists?(user: invite.user, organization: @organization)
    end
  end

  test "demote outside contributors from owner to maintainer role" do
    user = create(:user)
    ownership = create(:ownership, rubygem: @rubygem, user: user, role: :owner)

    @transfer.invites.create!(user: user, invitable: @transfer, role: :outside_contributor)
    @transfer.transfer!

    ownership.reload

    assert_equal "maintainer", ownership.role
  end

  test "keep outside contributors with maintainer role unchanged" do
    user = create(:user)
    ownership = create(:ownership, rubygem: @rubygem, user: user, role: :maintainer)

    @transfer.invites.create!(user: user, invitable: @transfer, role: :outside_contributor)
    @transfer.transfer!

    ownership.reload

    assert_equal "maintainer", ownership.role
  end

  test "not create organization membership for outside contributors" do
    user = create(:user)
    create(:ownership, rubygem: @rubygem, user: user, role: :owner)

    @transfer.invites.create!(user: user, invitable: @transfer, role: :outside_contributor)
    @transfer.transfer!

    refute Membership.exists?(user: user, organization: @organization)
  end

  test "updates the status and completed_at fields when transfer is successful" do
    @transfer.transfer!

    assert_predicate @transfer, :completed?
    assert_predicate @transfer.completed_at, :present?
  end

  test "not allowing transfer if rubygem already has an organization" do
    existing_organization = create(:organization)
    @rubygem.update!(organization: existing_organization)

    refute_predicate @transfer, :valid?
    assert_includes @transfer.errors[:rubygems], "#{@rubygem.name} is already owned by an organization"
  end

  test "skips existing members instead of creating a duplicate or changing their role" do
    co_owner = create(:user)
    create(:ownership, rubygem: @rubygem, user: co_owner, role: :owner)
    membership = create(:membership, :maintainer, user: co_owner, organization: @organization)
    @transfer.invites.create!(user: co_owner, role: :admin)

    OrganizationMailer.expects(:user_invited).never

    assert_no_difference -> { Membership.unscoped.where(organization: @organization).count } do
      @transfer.transfer!
    end

    assert_predicate @transfer, :completed?
    assert_equal "maintainer", membership.reload.role
    refute Ownership.exists?(user: co_owner, rubygem: @rubygem)
    assert_equal @organization, @rubygem.reload.organization
  end

  test "removes ownership for existing members even when invite is outside contributor" do
    co_owner = create(:user)
    create(:ownership, rubygem: @rubygem, user: co_owner, role: :owner)
    membership = create(:membership, :admin, user: co_owner, organization: @organization)
    @transfer.invites.create!(user: co_owner, role: :outside_contributor)

    @transfer.transfer!

    assert_equal "admin", membership.reload.role
    refute Ownership.exists?(user: co_owner, rubygem: @rubygem)
  end

  test "creates membership for new invitee and leaves existing member unchanged" do
    existing_member = create(:user)
    new_invitee = create(:user)
    create(:ownership, rubygem: @rubygem, user: existing_member, role: :owner)
    create(:ownership, rubygem: @rubygem, user: new_invitee, role: :owner)
    membership = create(:membership, :maintainer, user: existing_member, organization: @organization)
    @transfer.invites.create!(user: existing_member, role: :owner)
    @transfer.invites.create!(user: new_invitee, role: :admin)

    OrganizationMailer.expects(:user_invited).once.returns(stub(deliver_later: true))

    assert_difference -> { Membership.unscoped.where(organization: @organization).count }, 1 do
      @transfer.transfer!
    end

    assert_equal "maintainer", membership.reload.role
    assert Membership.exists?(user: new_invitee, organization: @organization, role: :admin)
    refute Ownership.exists?(user: existing_member, rubygem: @rubygem)
    refute Ownership.exists?(user: new_invitee, rubygem: @rubygem)
  end

  test "removes ownership for existing members even without an invite role" do
    co_owner = create(:user)
    create(:ownership, rubygem: @rubygem, user: co_owner, role: :owner)
    membership = create(:membership, :admin, user: co_owner, organization: @organization)
    @transfer.invites.create!(user: co_owner, role: nil)

    @transfer.transfer!

    assert_equal "admin", membership.reload.role
    refute Ownership.exists?(user: co_owner, rubygem: @rubygem)
  end

  test "does not review existing organization members on the users step" do
    co_owner = create(:user)
    outsider = create(:user)
    other_rubygem = create(:rubygem, owners: [@owner, co_owner, outsider])
    create(:membership, :admin, user: co_owner, organization: @organization)

    @transfer.rubygems = [other_rubygem.id]
    @transfer.save!

    reviewable_user_ids = @transfer.reviewable_invites.map(&:user_id)

    assert_includes reviewable_user_ids, outsider.id
    refute_includes reviewable_user_ids, co_owner.id
  end
end
