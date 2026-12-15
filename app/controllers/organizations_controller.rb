# frozen_string_literal: true

class OrganizationsController < Organizations::BaseController
  include GemSortable

  before_action :redirect_to_signin, except: :show, unless: :signed_in?
  before_action :redirect_to_new_mfa, except: :show, if: :mfa_required_not_yet_enabled?
  before_action :redirect_to_settings_strong_mfa_required, except: :show, if: :mfa_required_weak_level_enabled?

  before_action :find_organization, only: %i[show edit update]
  before_action :set_gem_sort, only: :show
  before_action :set_page, only: :show

  layout "subject"

  # GET /organizations
  def index
    @memberships = current_user.memberships.includes(:organization)
  end

  # GET /organizations/1
  def show
    @latest_events = [] # @organization.latest_events
    @gems = @organization
      .rubygems
      .with_versions
      .name_matches(params[:gem_filter])
      .sorted_by(@gem_sort)
      .page(@page)
      .preload(:most_recent_version, :gem_download)
      .load_async
    @gems_count = @organization.rubygems.with_versions.count
    @memberships = @organization.memberships.includes(:user)
    @memberships_count = @organization.memberships.count

    set_surrogate_key "organization/#{@organization.handle}"
    cache_expiry_headers(expiry: 60, fastly_expiry: 60) if cacheable_request?
  end

  def edit
    add_breadcrumb t("breadcrumbs.org_name", name: @organization.handle), organization_path(@organization)
    add_breadcrumb t("breadcrumbs.settings")

    authorize @organization
    verify_mfa_requirement!
  end

  def update
    authorize @organization
    verify_mfa_requirement!

    if enabling_mfa_requirement_without_mfa?
      @organization.errors.add(:mfa_required, :requires_your_mfa)
      render :edit, status: :unprocessable_content
    elsif @organization.update(organization_params)
      redirect_to organization_path(@organization)
    else
      render :edit, status: :unprocessable_content
    end
  end

  private

  def find_organization
    @organization = Organization.find_by_handle!(params[:id])
  end

  def verify_mfa_requirement!
    super(redirect_path: organization_path(@organization), message_key: "organizations.mfa_required_html")
  end

  def enabling_mfa_requirement_without_mfa?
    !@organization.mfa_required? && ActiveModel::Type::Boolean.new.cast(organization_params[:mfa_required]) && !current_user.mfa_enabled?
  end

  def organization_params
    params.expect(organization: %i[name mfa_required])
  end
end
