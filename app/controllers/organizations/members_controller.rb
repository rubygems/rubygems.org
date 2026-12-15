# frozen_string_literal: true

class Organizations::MembersController < Organizations::BaseController
  before_action :find_membership, only: %i[edit update destroy resend_invitation]

  skip_before_action :redirect_to_signin, only: %i[index]

  rescue_from Pundit::NotAuthorizedError, with: :render_not_found

  def index
    @can_list_memberships = OrganizationPolicy.new(current_user, @organization).list_memberships?
    if @can_list_memberships
      @memberships = @organization.memberships_including_unconfirmed.includes(:user)
      @memberships_count = @organization.memberships_including_unconfirmed.count
    else
      @memberships = @organization.memberships.includes(:user)
      @memberships_count = @organization.memberships.count
    end

    set_surrogate_key "organization/#{@organization.handle}/members"
    cache_expiry_headers(expiry: 60, fastly_expiry: 60) if cacheable_request?
  end

  def new
    authorize @organization, :invite_member?

    @membership = @organization.memberships.build
    authorize @membership, :create?
    verify_mfa_requirement!
  end

  def edit
    authorize @membership, :edit?
    verify_mfa_requirement!
  end

  def create
    authorize @organization, :invite_member?

    @membership = @organization.memberships.build(membership_params[:membership].except(:user))
    @membership.user = User.find_by(handle: membership_params[:membership][:user])
    @membership.invited_by = current_user
    authorize @membership, :create?
    verify_mfa_requirement!

    if @membership.save
      OrganizationMailer.user_invited(@membership).deliver_later
      redirect_to organization_memberships_path(@organization), notice: t(".member_invited")
    else
      render :new, status: :unprocessable_content
    end
  end

  def update
    @membership.assign_attributes(membership_params[:membership])
    authorize @membership, :update?
    verify_mfa_requirement!
    if @membership.save
      redirect_to organization_memberships_path(@organization), notice: t(".member_updated")
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    authorize @membership, :destroy?
    verify_mfa_requirement!
    return redirect_to organization_memberships_path(@organization), alert: t(".cannot_remove_self") if current_user == @membership.user
    @membership.destroy!

    redirect_to organization_memberships_path(@organization), notice: t(".member_removed")
  end

  def resend_invitation
    return redirect_to organization_memberships_path(@organization), alert: t(".already_confirmed") if @membership.confirmed?

    authorize @organization, :invite_member?
    verify_mfa_requirement!

    @membership.refresh_invitation!
    OrganizationMailer.user_invited(@membership).deliver_later
    redirect_to organization_memberships_path(@organization), notice: t(".invitation_resent")
  end

  private

  def verify_mfa_requirement!
    super(redirect_path: organization_memberships_path(@organization), message_key: "organizations.members.mfa_required_html")
  end

  def find_membership
    @membership = @organization.memberships_including_unconfirmed.find(params.expect(:id))
  end

  def membership_params
    params.permit(membership: %i[user role])
  end
end
