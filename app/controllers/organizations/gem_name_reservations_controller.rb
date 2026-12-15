# frozen_string_literal: true

class Organizations::GemNameReservationsController < Organizations::BaseController
  PER_PAGE = 50

  before_action :set_page, only: :index
  before_action :verify_mfa_requirement, only: %i[new create destroy]

  rescue_from Pundit::NotAuthorizedError, with: :render_not_found

  def index
    authorize @organization, :list_gem_name_reservations?

    reservations = @organization.gem_name_reservations.order(:name)
    @gem_name_reservations_count = reservations.count
    @gem_name_reservations = reservations.page(@page).per(PER_PAGE)
  end

  def new
    @gem_name_reservation = @organization.gem_name_reservations.build
    authorize @gem_name_reservation, :new?
  end

  def create
    @gem_name_reservation = @organization.gem_name_reservations.build(gem_name_reservation_params)
    authorize @gem_name_reservation, :create?

    if @gem_name_reservation.save
      redirect_to organization_gem_name_reservations_path(@organization), notice: t(".gem_name_reserved")
    else
      render :new, status: :unprocessable_content
    end
  end

  def destroy
    @gem_name_reservation = @organization.gem_name_reservations.find(params.expect(:id))
    authorize @gem_name_reservation, :destroy?

    @gem_name_reservation.destroy!

    redirect_to organization_gem_name_reservations_path(@organization), notice: t(".gem_name_reservation_removed")
  end

  private

  def verify_mfa_requirement
    return unless @organization.mfa_required?
    return if current_user.mfa_enabled?

    message = t("organizations.gem_name_reservations.mfa_required_html", settings_path: edit_settings_path)
    redirect_to organization_gem_name_reservations_path(@organization), alert_html: message
  end

  def gem_name_reservation_params
    params.expect(gem_name_reservation: [:name])
  end
end
