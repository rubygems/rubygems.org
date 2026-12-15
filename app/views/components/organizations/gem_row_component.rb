# frozen_string_literal: true

class Organizations::GemRowComponent < ApplicationComponent
  extend Phlex::Rails::HelperMacros

  register_output_helper :version_number
  register_output_helper :download_count_component
  register_output_helper :version_date_component

  prop :rubygem
  prop :version

  def view_template
    version = @version || @rubygem.most_recent_version

    div(class: "flex flex-col w-full justify-between") do
      div(class: "flex flex-row w-full items-center justify-between") do
        h4(class: "text-b1 flex", data: { testid: "gem-row-name" }) { @rubygem.name }
        version_number(version) if version
      end
      div(class: "flex flex-row w-full items-center justify-between") do
        download_count_component(@rubygem, class: "flex")
        div(class: "flex text-neutral-600") { version_date_component(version) } if version
      end
    end
  end
end
