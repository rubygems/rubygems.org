# frozen_string_literal: true

class Organizations::Teams::GemsComponent < ApplicationComponent
  prop :team
  prop :rubygems
  prop :assignable_rubygems
  prop :other_team_counts
  prop :can_manage

  def view_template
    div(data: { testid: "team-gems" }) do
      render CardComponent.new do |card|
        card.head { card.title t(".gems"), icon: "gems", count: @rubygems.size }
        @rubygems.empty? ? empty_state : gem_list(card)
      end

      assign_gems_form if @can_manage && @assignable_rubygems.any?
    end
  end

  private

  def organization = @team.organization

  def empty_state
    p(class: "text-b2 italic text-neutral-600 dark:text-neutral-400", data: { testid: "team-gems-empty" }) { t(".no_gems") }
  end

  def gem_list(card)
    card.divided_list do
      @rubygems.each do |rubygem|
        trailing = -> { unassign_button(rubygem) } if @can_manage
        card.list_item_to(rubygem_path(rubygem.slug), trailing:, data: { turbo: false, testid: "team-gem" }) do
          render Organizations::GemRowComponent.new(rubygem:, version: rubygem.latest_version)
        end
      end
    end
  end

  def unassign_button(rubygem)
    render ButtonComponent.new(t(".unassign"), organization_team_gem_path(organization, @team, rubygem.name),
      method: :delete, style: :outline, color: :red, size: :small,
      data: { testid: "remove-team-gem", confirm: t(".confirm_unassign", name: rubygem.name, team: @team.name) })
  end

  def assign_gems_form
    render CardComponent.new do |card|
      card.head { card.title t(".assign_gems") }
      form(action: organization_team_gems_path(organization, @team), method: "post", data: { testid: "add-team-gems" }) do
        input(type: "hidden", name: "authenticity_token", value: view_context.form_authenticity_token)
        div(class: "grid grid-cols-1 md:grid-cols-2 gap-4 mb-6") do
          @assignable_rubygems.each { |rubygem| gem_option(rubygem) }
        end
        div(class: "flex justify-end") do
          render ButtonComponent.new(t(".assign_selected"), type: :submit, size: :small, data: { testid: "add-team-gems-submit" })
        end
      end
    end
  end

  def gem_option(rubygem)
    label(class: "flex items-start gap-3 cursor-pointer", data: { testid: "add-gem-option" }) do
      input(type: "checkbox", name: "rubygem_ids[]", value: rubygem.id, class: "mt-1 rounded border-neutral-300 dark:border-neutral-700")
      div(class: "flex flex-col") do
        span(class: "font-semibold text-neutral-800 dark:text-white") { rubygem.name }
        p(class: "text-b3 text-neutral-600 dark:text-neutral-400") do
          if (number = rubygem.latest_version&.number)
            plain number
            plain " · "
          end
          span(data: { testid: "add-gem-other-teams" }) { t(".other_teams", count: @other_team_counts.fetch(rubygem.id, 0)) }
        end
      end
    end
  end
end
