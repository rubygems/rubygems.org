# frozen_string_literal: true

require "test_helper"

class OrganizationDomainConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  module PauseAfterLimitCheck
    mattr_accessor :arrived, :release

    def organization_under_limit
      return super unless PauseAfterLimitCheck.arrived

      super
      PauseAfterLimitCheck.arrived << true
      Timeout.timeout(1) { PauseAfterLimitCheck.release.pop }
    rescue Timeout::Error
      nil
    end
  end

  setup do
    @actor = create(:user)
    @organization = create(:organization)
    OrganizationDomain::LIMIT.pred.times { |i| create(:organization_domain, organization: @organization, domain: "d#{i}.example.com") }
    PauseAfterLimitCheck.arrived = Queue.new
    PauseAfterLimitCheck.release = Queue.new
    OrganizationDomain.prepend(PauseAfterLimitCheck) unless OrganizationDomain <= PauseAfterLimitCheck
  end

  teardown do
    PauseAfterLimitCheck.arrived = nil
    PauseAfterLimitCheck.release = nil
    if @organization
      OrganizationDomain.where(organization_id: @organization.id).delete_all
      Events::OrganizationEvent.where(organization_id: @organization.id).delete_all
      @organization.delete
    end
    if @actor
      Events::UserEvent.where(user_id: @actor.id).delete_all
      @actor.delete
    end
  end

  test "two adds racing for the last slot cannot both get past the limit" do
    threads = %w[a b].map do |name|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          OrganizationDomain.add(organization: Organization.find(@organization.id), domain: "#{name}.example.com", actor: @actor)
        end
      end
    end

    Timeout.timeout(5) { PauseAfterLimitCheck.arrived.pop }
    PauseAfterLimitCheck.arrived.pop(timeout: 1)
    2.times { PauseAfterLimitCheck.release << true }
    records = threads.map(&:value)

    assert_equal 1, records.count(&:persisted?)
    assert_equal OrganizationDomain::LIMIT, OrganizationDomain.where(organization: @organization).count
  end
end
