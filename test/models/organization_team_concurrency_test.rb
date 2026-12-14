# frozen_string_literal: true

require "test_helper"

class OrganizationTeamConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup do
    @actor = create(:user)
    @organization = create(:organization)
    @team = create(:organization_team, organization: @organization)
    @rubygem = create(:rubygem, organization: @organization)
  end

  teardown do
    Events::OrganizationEvent.where(organization: @organization).delete_all
    TeamGemResponsibility.where(organization_team: @team).delete_all
    @team.delete
    @rubygem.destroy!
    @organization.destroy!
    @actor.destroy!
    GemDownload.delete_all
  end

  test "concurrent assigns of the same gem assign it once" do
    errors = Queue.new
    ready = Queue.new
    start = Queue.new

    threads = Array.new(2) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          team = OrganizationTeam.find(@team.id)
          rubygem = Rubygem.find(@rubygem.id)
          ready << true
          start.pop
          team.assign_rubygems!([rubygem], actor: @actor)
        rescue StandardError => e
          errors << e
        end
      end
    end

    2.times { ready.pop }
    2.times { start << true }
    threads.each(&:join)

    assert_empty Array.new(errors.size) { errors.pop }
    assert_equal 1, TeamGemResponsibility.where(organization_team: @team).count
    assert_equal 1, Events::OrganizationEvent.where(organization: @organization, tag: Events::OrganizationEvent::TEAM_GEM_ASSIGNED).count
  end

  test "concurrent unassigns of the same gem unassign it once" do
    @team.assign_rubygems!([@rubygem], actor: @actor)
    first_done = Queue.new
    release = Queue.new

    first = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        OrganizationTeam.transaction do
          OrganizationTeam.find(@team.id).unassign_rubygem!(Rubygem.find(@rubygem.id), actor: @actor)
          first_done << true
          release.pop
        end
      end
    end

    first_done.pop
    second = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        OrganizationTeam.find(@team.id).unassign_rubygem!(Rubygem.find(@rubygem.id), actor: @actor)
        nil
      rescue StandardError => e
        e
      end
    end

    Timeout.timeout(5) { Thread.pass until second.status == "sleep" || !second.alive? }
    sleep 0.2
    release << true
    first.join

    assert_kind_of ActiveRecord::RecordNotFound, second.value
    assert_equal 1, Events::OrganizationEvent.where(organization: @organization, tag: Events::OrganizationEvent::TEAM_GEM_UNASSIGNED).count
  end
end
