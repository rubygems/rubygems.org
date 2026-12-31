# frozen_string_literal: true

class VersionsController < ApplicationController
  before_action :find_rubygem

  layout "subject", only: %i[show index]

  def index
    set_page
    @latest_version      = @rubygem.most_recent_version
    @versioned_links     = @rubygem.links(@latest_version) if @latest_version
    @oldest_version_date = @rubygem.versions.oldest_authored_at
    version_ids = @rubygem.versions.not_staged.by_display_order.select(:id).page(@page).per(Gemcutter::VERSIONS_PER_PAGE).load
    versions = @rubygem.versions.unscope(where: :rubygem_id).where(id: version_ids.map(&:id)).by_display_order.to_a
    @versions = Kaminari.paginate_array(versions, total_count: version_ids.total_count,
                                                  limit: version_ids.limit_value, offset: version_ids.offset_value)
    @advisories = @rubygem.advisories.visible.to_a
    if @latest_version
      add_breadcrumb @rubygem.name, rubygem_path(@rubygem.slug)
      add_breadcrumb t("breadcrumbs.versions")
    end
    set_surrogate_key "gem/#{@rubygem.name}/versions"
    cache_expiry_headers(expiry: 60, fastly_expiry: 60) if cacheable_request?
  end

  def show
    @latest_version  = @rubygem.find_version_by_slug!(params[:id])
    @versions        = @rubygem.public_versions_with_extra_version(@latest_version)
    @versioned_links = @rubygem.links(@latest_version)
    @previous_version, @next_version = @latest_version.previous_and_next_in_display_order
    @advisories = @rubygem.advisories.visible.to_a
    @on_version_page = true
    add_breadcrumb @rubygem.name, rubygem_path(@rubygem.slug)
    if @latest_version == @rubygem.most_recent_version
      add_breadcrumb t("breadcrumbs.latest_version", version: @latest_version.display_id)
    else
      add_breadcrumb @latest_version.display_id
    end
    render "rubygems/show"
    set_surrogate_key "gem/#{@rubygem.name}"
    cache_expiry_headers(expiry: 60, fastly_expiry: 60) if cacheable_request?
  end
end
