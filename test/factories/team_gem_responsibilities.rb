# frozen_string_literal: true

FactoryBot.define do
  factory :team_gem_responsibility do
    organization_team
    rubygem { association(:rubygem, organization: organization_team.organization, number: "1.0.0") }
  end
end
