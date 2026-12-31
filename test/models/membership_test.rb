# frozen_string_literal: true

require "test_helper"

class MembershipTest < ActiveSupport::TestCase
  should belong_to(:organization)
  should belong_to(:user)

  setup do
    @owner = create(:user)
    @organization = create(:organization, owners: [@owner])
    @user = create(:user)
  end

  should "not require the invited_by field if the membership is the owner from onboarding" do
    membership = Membership.new(organization: @organization, user: @user, invited_by: @owner, confirmed_at: Time.zone.now)

    assert_predicate membership, :valid?
  end

  should "be unconfirmed by default" do
    membership = Membership.create!(organization: @organization, user: @user, invited_by: @owner)

    refute_predicate membership, :confirmed?
  end

  should "have a default role" do
    membership = Membership.create!(organization: @organization, user: @user, invited_by: @owner)

    assert_predicate membership, :maintainer?
  end

  context ".confirmed" do
    should "be confirmed with confirmed_at" do
      membership = Membership.create!(organization: @organization, user: @user, invited_by: @owner, confirmed_at: 5.minutes.ago)

      assert_includes(Membership.confirmed, membership)
    end
  end

  context "#create" do
    should "set the invitation_expires_at timestamp" do
      freeze_time do
        membership = Membership.create!(organization: @organization, user: @user, invited_by: @owner)

        assert_equal membership.invitation_expires_at, Gemcutter::MEMBERSHIP_INVITE_EXPIRES_AFTER.from_now
      end
    end
  end

  context "#confirm!" do
    should "set the confirmed_at timestamp to now" do
      freeze_time do
        membership = Membership.create!(organization: @organization, user: @user, invited_by: @owner)

        assert membership.confirm!
        assert_equal Time.zone.now, membership.confirmed_at
      end
    end

    should "add the member to the default teams with the member as actor" do
      membership = create(:membership, :pending)

      assert membership.confirm!

      team = membership.organization.organization_teams.default_teams.sole

      assert_includes team.memberships, membership

      event = membership.organization.events.find_by(tag: Events::OrganizationEvent::TEAM_MEMBER_ADDED)

      assert_equal membership.user, event.additional.actor_gid.find
    end

    should "not add an expired invitation to any team" do
      membership = create(:membership, :pending)
      membership.update!(invitation_expires_at: 1.minute.ago)

      refute membership.confirm!
      assert_empty membership.organization_team_memberships
      refute membership.organization.events.exists?(tag: Events::OrganizationEvent::TEAM_MEMBER_ADDED)
    end

    should "leave the membership unconfirmed when the team add fails" do
      membership = create(:membership, :pending)
      Organization.any_instance.stubs(:add_to_default_teams!).raises(ActiveRecord::RecordInvalid)

      assert_raises(ActiveRecord::RecordInvalid) { membership.confirm! }
      assert_nil membership.reload.confirmed_at
    end

    should "not confirm an expired invitation" do
      membership = Membership.create!(organization: @organization, user: @user, invited_by: @owner)
      membership.update!(invitation_expires_at: 1.day.ago)

      refute membership.confirm!
      assert_nil membership.reload.confirmed_at
    end
  end

  context "#invitation_expired?" do
    should "be false before invitation_expires_at" do
      membership = Membership.create!(organization: @organization, user: @user, invited_by: @owner)

      refute_predicate membership, :invitation_expired?
    end

    should "be true after invitation_expires_at" do
      membership = Membership.create!(organization: @organization, user: @user, invited_by: @owner)
      membership.update!(invitation_expires_at: 1.second.ago)

      assert_predicate membership, :invitation_expired?
    end

    should "be true when invitation_expires_at is nil" do
      membership = Membership.create!(organization: @organization, user: @user, invited_by: @owner)
      membership.update!(invitation_expires_at: nil)

      assert_predicate membership, :invitation_expired?
    end

    should "be false for a confirmed membership past its invitation window" do
      membership = Membership.create!(organization: @organization, user: @user, invited_by: @owner)

      assert membership.confirm!

      membership.update!(invitation_expires_at: 1.day.ago)

      refute_predicate membership, :invitation_expired?
    end

    should "be false for a confirmed membership with no invitation expiry" do
      membership = Membership.create!(organization: @organization, user: @user, invited_by: @owner)

      assert membership.confirm!

      membership.update!(invitation_expires_at: nil)

      refute_predicate membership, :invitation_expired?
    end
  end

  context "#refresh_invitation!" do
    should "update the invitation_expires_at timestamp" do
      freeze_time do
        membership = Membership.create!(organization: @organization, user: @user, invited_by: @owner, invitation_expires_at: 1.day.ago)
        membership.refresh_invitation!

        assert_equal Gemcutter::MEMBERSHIP_INVITE_EXPIRES_AFTER.from_now, membership.invitation_expires_at
      end
    end
  end

  context ".update_push_notifier" do
    should "enable and disable push_notifier for memberships" do
      membership = Membership.create!(organization: @organization, user: @user, invited_by: @owner, confirmed_at: Time.zone.now)

      Membership.update_push_notifier([membership.id], [])

      assert_predicate membership.reload, :push_notifier?

      Membership.update_push_notifier([], [membership.id])

      refute_predicate membership.reload, :push_notifier?
    end
  end
  context "#remove_from_organization!" do
    setup do
      @membership = create(:membership, organization: @organization, user: @user)
      @teams = create_list(:organization_team, 2, organization: @organization)
      @teams.each { |team| create(:organization_team_membership, organization_team: team, membership: @membership) }
    end

    should "destroy the membership and record a team member removed event for each team" do
      removed_events = -> { @organization.events.where(tag: Events::OrganizationEvent::TEAM_MEMBER_REMOVED) }

      assert_difference -> { Membership.count }, -1 do
        assert_difference -> { OrganizationTeamMembership.count }, -2 do
          assert_difference -> { removed_events.call.count }, 2 do
            @membership.remove_from_organization!(actor: @owner)
          end
        end
      end

      events = removed_events.call.order(:id)

      assert_equal(@teams.map(&:handle), events.map { it.additional.team })
      assert(events.all? { it.additional.member == @user.display_handle })
      assert(events.all? { it.additional.actor == @owner.display_handle })
    end

    should "record no events for a membership on no teams" do
      other = create(:membership, organization: @organization)

      assert_difference -> { Membership.count }, -1 do
        assert_no_difference -> { Events::OrganizationEvent.count } do
          other.remove_from_organization!(actor: @owner)
        end
      end
    end
  end
end
