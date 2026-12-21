# frozen_string_literal: true

require "test_helper"

class Organizations::Teams::GemsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @organization = create(:organization)
    @user = create(:user)
    @membership = create(:membership, organization: @organization, user: @user, role: :admin)
    @team = create(:organization_team, organization: @organization, handle: "core")
    enable_feature(FeatureFlag::ORGANIZATION_TEAMS, actor: @organization)

    post session_path(session: { who: @user.handle, password: PasswordHelpers::SECURE_TEST_PASSWORD })
  end

  teardown do
    disable_feature(FeatureFlag::ORGANIZATION_TEAMS)
  end

  def sign_in_as(user)
    delete sign_out_path
    post session_path(session: { who: user.handle, password: PasswordHelpers::SECURE_TEST_PASSWORD })
  end

  def assert_no_team_changes(&)
    assert_no_difference [-> { TeamGemResponsibility.count }, -> { Events::OrganizationEvent.count }], &
  end

  def org_gem(name)
    create(:rubygem, name:, organization: @organization, number: "1.0.0")
  end

  def assign(*rubygems)
    post organization_team_gems_path(@organization, @team), params: { rubygem_ids: rubygems.map(&:id) }
  end

  def unassign(rubygem = @assigned)
    delete organization_team_gem_path(@organization, @team, rubygem.name)
  end

  def sign_in_pending_admin
    invitee = create(:user)
    create(:membership, :pending, organization: @organization, user: invitee, role: :admin)
    sign_in_as(invitee)
  end

  def sign_in_other_org_admin
    outsider = create(:user)
    create(:membership, user: outsider, role: :admin)
    sign_in_as(outsider)
  end

  context "POST /organizations/:organization_id/teams/:team_id/gems" do
    setup do
      @alpha = org_gem("alpha")
      @beta = org_gem("beta")
    end

    should "assign the selected gems for an admin" do
      assert_difference -> { @team.team_gem_responsibilities.count }, 2 do
        assign(@alpha, @beta)
      end

      assert_redirected_to organization_team_path(@organization, @team)
      assert_equal "Assigned 2 gems to the team.", flash[:notice]
      assert_equal [@alpha, @beta].sort_by(&:id), @team.rubygems.sort_by(&:id)
    end

    should "assign the selected gems for an owner" do
      @membership.update!(role: :owner)

      assert_difference -> { @team.team_gem_responsibilities.count }, 1 do
        assign(@alpha)
      end

      assert_equal "Assigned 1 gem to the team.", flash[:notice]
    end

    should "record an assigned event per gem" do
      assert_difference -> { @organization.events.where(tag: Events::OrganizationEvent::TEAM_GEM_ASSIGNED).count }, 2 do
        assign(@alpha, @beta)
      end
    end

    should "ignore ineligible ids" do
      foreign = create(:rubygem, organization: create(:organization), number: "1.0.0")
      unpublished = create(:rubygem, organization: @organization)
      already = create(:team_gem_responsibility, organization_team: @team).rubygem

      assert_difference [-> { TeamGemResponsibility.count }, -> { Events::OrganizationEvent.count }], 1 do
        assign(foreign, unpublished, already, @alpha)
      end

      assert_equal [already, @alpha].sort_by(&:id), @team.rubygems.sort_by(&:id)
    end

    should "assign nothing and explain when a selected gem moved to another organization" do
      OrganizationTeam.any_instance.stubs(:assignable_rubygems).returns(stub(where: [@alpha, @beta]))
      @beta.update!(organization: create(:organization))

      assert_no_team_changes { assign(@alpha, @beta) }

      assert_redirected_to organization_team_path(@organization, @team)
      assert_equal "Those gems could not be assigned because the team changed. Please try again.", flash[:alert]
      assert_empty @team.rubygems
    end

    should "assign nothing and explain when a selected gem was deleted" do
      deleted = create(:rubygem, name: "deleted", organization: @organization)
      OrganizationTeam.any_instance.stubs(:assignable_rubygems).returns(stub(where: [@alpha, deleted]))
      Linkset.where(rubygem_id: deleted.id).delete_all
      Rubygem.where(id: deleted.id).delete_all

      assert_no_team_changes { assign(@alpha, deleted) }

      assert_redirected_to organization_team_path(@organization, @team)
      assert_equal "Those gems could not be assigned because the team changed. Please try again.", flash[:alert]
      assert_empty @team.rubygems
    end

    should "alert when nothing selected" do
      assert_no_team_changes { post organization_team_gems_path(@organization, @team) }

      assert_redirected_to organization_team_path(@organization, @team)
      assert_equal "Select at least one gem to assign.", flash[:alert]
    end

    should "be not found for a maintainer" do
      @membership.update!(role: :maintainer)

      assert_no_team_changes { assign(@alpha) }

      assert_response :not_found
    end

    should "be not found for a non-member" do
      sign_in_as(create(:user))

      assert_no_team_changes { assign(@alpha) }

      assert_response :not_found
    end

    should "be not found for an admin whose invitation is still pending" do
      sign_in_pending_admin

      assert_no_team_changes { assign(@alpha) }

      assert_response :not_found
    end

    should "be not found for an admin of a different organization" do
      sign_in_other_org_admin

      assert_no_team_changes { assign(@alpha) }

      assert_response :not_found
    end

    should "be not found when the feature is disabled for the organization" do
      disable_feature(FeatureFlag::ORGANIZATION_TEAMS)

      assert_no_team_changes { assign(@alpha) }

      assert_response :not_found
    end

    should "redirect to sign in when signed out" do
      delete sign_out_path

      assert_no_team_changes { assign(@alpha) }

      assert_redirected_to sign_in_path
    end
  end

  context "DELETE /organizations/:organization_id/teams/:team_id/gems/:id" do
    setup do
      @assigned = create(:team_gem_responsibility, organization_team: @team).rubygem
    end

    should "unassign the gem for an admin" do
      assert_difference -> { @team.team_gem_responsibilities.count }, -1 do
        assert_difference -> { @organization.events.where(tag: Events::OrganizationEvent::TEAM_GEM_UNASSIGNED).count }, 1 do
          unassign
        end
      end

      assert_redirected_to organization_team_path(@organization, @team)
      assert_equal "Unassigned #{@assigned.name} from the team.", flash[:notice]
    end

    should "unassign a gem with a dot in its name" do
      dotted = org_gem("acme.client")
      @team.team_gem_responsibilities.create!(rubygem: dotted)

      assert_difference -> { @team.team_gem_responsibilities.count }, -1 do
        unassign(dotted)
      end

      assert_equal "Unassigned acme.client from the team.", flash[:notice]
    end

    should "be not found for a gem not assigned to the team" do
      other_team = create(:organization_team, organization: @organization)
      elsewhere = create(:team_gem_responsibility, organization_team: other_team).rubygem

      assert_no_team_changes { unassign(elsewhere) }

      assert_response :not_found
    end

    should "not unassign a gem from another organization's team with the same handle" do
      foreign_team = create(:organization_team, handle: "core")
      foreign_gem = create(:team_gem_responsibility, organization_team: foreign_team).rubygem

      assert_no_team_changes { unassign(foreign_gem) }

      assert_response :not_found
    end

    should "be not found for a maintainer" do
      @membership.update!(role: :maintainer)

      assert_no_team_changes { unassign }

      assert_response :not_found
    end

    should "be not found for a non-member" do
      sign_in_as(create(:user))

      assert_no_team_changes { unassign }

      assert_response :not_found
    end

    should "be not found for an admin whose invitation is still pending" do
      sign_in_pending_admin

      assert_no_team_changes { unassign }

      assert_response :not_found
    end

    should "be not found for an admin of a different organization" do
      sign_in_other_org_admin

      assert_no_team_changes { unassign }

      assert_response :not_found
    end

    should "be not found when the feature is disabled for the organization" do
      disable_feature(FeatureFlag::ORGANIZATION_TEAMS)

      assert_no_team_changes { unassign }

      assert_response :not_found
    end

    should "redirect to sign in when signed out" do
      delete sign_out_path

      assert_no_team_changes { unassign }

      assert_redirected_to sign_in_path
    end
  end
end
