# frozen_string_literal: true

class DependenciesController < ApplicationController
  include LatestVersion

  before_action :find_rubygem, only: [:show]
  before_action :latest_version_by_slug, only: [:show]
  before_action :find_versioned_links, only: [:show], if: -> { request.format.html? }

  layout "subject"

  def show
    @dependencies = Hash.new { |h, k| h[k] = [] }
    dependencies = @latest_version.dependencies.strict_loading.preload(:rubygem)
    versions_by_rubygem_id = dependency_versions(dependencies)

    dependencies.each do |dependency|
      if dependency.unresolved_name.nil? && dependency.rubygem
        gem_name = dependency.rubygem.name
        versions = versions_by_rubygem_id.fetch(dependency.rubygem_id, [])
        version = dep_resolver(gem_name, dependency, @latest_version.platform, versions)
        @dependencies[dependency.scope] << [gem_name, version, dependency.requirements]
      else
        # unresolved dependencies have no gem page to link to; list them by name only
        @dependencies[dependency.scope] << [dependency.name, nil, dependency.requirements]
      end
    end

    respond_to do |format|
      format.json { render json: json_return }
      format.html do
        @reverse_dependencies = @latest_version.indexed ? reverse_dependencies : []
        add_breadcrumbs
      end
    end
    set_surrogate_key "gem/#{@rubygem.name}/dependencies"
    cache_expiry_headers(expiry: 60, fastly_expiry: 60) if cacheable_request?
  end

  private

  def reverse_dependencies
    ids = Rails.cache.fetch(["dependencies", "reverse_dependencies", @rubygem.id], expires_in: 15.minutes, race_condition_ttl: 30.seconds) do
      @rubygem.unique_reverse_dependencies.by_downloads.limit(10).pluck(:id)
    end
    return [] if ids.empty?

    rubygems = Rubygem.where(id: ids).preload(:gem_download, :most_recent_version).index_by(&:id)
    ids.filter_map { |id| rubygems[id] }
  end

  def add_breadcrumbs
    add_breadcrumb @rubygem.name, rubygem_path(@rubygem.slug)
    if @latest_version == @rubygem.most_recent_version
      add_breadcrumb t("breadcrumbs.latest_version", version: @latest_version.slug), rubygem_path(@rubygem.slug)
    else
      add_breadcrumb @latest_version.slug, rubygem_version_path(@rubygem.slug, @latest_version.slug)
    end
    add_breadcrumb t("rubygems.show.tabs.dependencies")
  end

  def dependency_versions(dependencies)
    rubygems_by_id = dependencies.each_with_object({}) do |dependency, memo|
      memo[dependency.rubygem_id] = dependency.rubygem if dependency.unresolved_name.nil? && dependency.rubygem
    end
    return {} if rubygems_by_id.empty?

    keys_by_id = rubygems_by_id.each_key.index_with { |id| ["dependencies", "public_versions", id] }
    cached = Rails.cache.read_multi(*keys_by_id.values)

    versions_by_id = keys_by_id.filter_map { |id, key| [id, cached[key]] if cached.key?(key) }.to_h
    missing_rubygems = rubygems_by_id.except(*versions_by_id.keys)
    return versions_by_id if missing_rubygems.empty?

    fetched = fetch_dependency_versions(missing_rubygems)
    Rails.cache.write_multi(fetched.transform_keys { |id| keys_by_id[id] }, expires_in: 15.minutes)
    versions_by_id.merge(fetched)
  end

  def fetch_dependency_versions(rubygems_by_id)
    fetched = rubygems_by_id.each_key.index_with { [] }
    Version.where(rubygem_id: rubygems_by_id.keys)
      .order(:rubygem_id)
      .by_position
      .published
      .pluck(:rubygem_id, :full_name, :number, :platform)
      .each do |rubygem_id, full_name, number, platform|
        slug = full_name.delete_prefix("#{rubygems_by_id[rubygem_id].name}-")
        fetched[rubygem_id] << [slug, number, platform]
      end
    fetched
  end

  def dep_resolver(name, dependency, platform, versions)
    requirements = dependency.clean_requirements
    reqs = Gem::Dependency.new(name, requirements.split(/\s*,\s*/))
    target_platform = Gem::Platform.new(platform)
    fallback_slug = nil

    versions.each do |slug, number, dep_platform|
      next unless reqs.match?(name, number)

      return slug if dep_platform == platform || target_platform == Gem::Platform.new(dep_platform)

      fallback_slug ||= slug
    end

    fallback_slug
  end

  def json_return
    {
      run_html: render_str_call("runtime"),
      dev_html: render_str_call("development")
    }
  end

  def render_str_call(scope)
    local_var = { scope: scope, dependencies: @dependencies, gem_name: @latest_version.rubygem.name }
    self.class.renderer.new(request.env).render(partial: "dependencies/dependencies", formats: [:html], locals: local_var)
  end
end
