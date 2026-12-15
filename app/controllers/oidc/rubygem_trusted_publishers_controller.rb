# frozen_string_literal: true

class OIDC::RubygemTrustedPublishersController < ApplicationController
  include OIDC::Concerns::TrustedPublisherCreation
  include LatestVersion

  before_action :find_rubygem
  before_action :find_rubygem_trusted_publisher, except: %i[index new create]
  before_action :verify_mfa_requirement, only: %i[new create destroy]
  before_action :latest_version, only: %i[index new create]
  before_action :find_versioned_links, only: %i[index new create]

  layout "subject"

  def index
    add_breadcrumb @rubygem.name, rubygem_path(@rubygem.slug)
    add_breadcrumb t(".title")
    render OIDC::RubygemTrustedPublishers::IndexView.new(
      rubygem: @rubygem,
      trusted_publishers: @rubygem.oidc_rubygem_trusted_publishers.includes(:trusted_publisher).page(@page).strict_loading
    )
  end

  def new
    add_breadcrumb @rubygem.name, rubygem_path(@rubygem.slug)
    add_breadcrumb t(".title")
    render OIDC::RubygemTrustedPublishers::NewView.new(
      rubygem_trusted_publisher: @rubygem.oidc_rubygem_trusted_publishers.new(trusted_publisher: gh_actions_trusted_publisher)
    )
  end

  def create
    trusted_publisher = authorize @rubygem.oidc_rubygem_trusted_publishers.new(create_params)
    if trusted_publisher.save
      redirect_to rubygem_trusted_publishers_path(@rubygem.slug), flash: { notice: t(".success") }
    else
      flash.now[:error] = trusted_publisher.errors.full_messages.to_sentence
      render OIDC::RubygemTrustedPublishers::NewView.new(
        rubygem_trusted_publisher: trusted_publisher
      ), status: :unprocessable_content
    end
  end

  def destroy
    if @rubygem_trusted_publisher.destroy
      redirect_to rubygem_trusted_publishers_path(@rubygem.slug), flash: { notice: t(".success") }
    else
      redirect_back_or_to(rubygem_trusted_publishers_path(@rubygem.slug),
flash: { error: @rubygem_trusted_publisher.errors.full_messages.to_sentence })
    end
  end

  private

  def create_params
    params.expect(
      create_params_key => [
        :trusted_publisher_type,
        trusted_publisher_attributes: @trusted_publisher_type.permitted_attributes
      ]
    )
  end

  def create_params_key = :oidc_rubygem_trusted_publisher

  def find_rubygem
    super
    return unless @rubygem

    authorize @rubygem, :configure_trusted_publishers?
  end

  def verify_mfa_requirement
    return if @rubygem.mfa_requirement_satisfied_for?(current_user)

    message = t("oidc.rubygem_trusted_publishers.mfa_required_html", settings_path: edit_settings_path)
    redirect_to rubygem_trusted_publishers_path(@rubygem.slug), flash: { error_html: message }
  end

  def find_rubygem_trusted_publisher
    @rubygem_trusted_publisher = authorize @rubygem.oidc_rubygem_trusted_publishers.find(params.expect(:id))
  end

  def gh_actions_trusted_publisher
    github_params = helpers.github_params(@rubygem)

    publisher = OIDC::TrustedPublisher::GitHubAction.new
    if github_params
      publisher.repository_owner = github_params[:user]
      publisher.repository_name = github_params[:repo]
      publisher.workflow_filename = workflow_filename(publisher.repository)
    end
    publisher
  end

  def workflow_filename(repo)
    paths = Octokit.contents(repo, path: ".github/workflows").lazy.select { it.type == "file" }.map(&:name).grep(/\.ya?ml\z/)
    paths.max_by { |path| [path.include?("release"), path.include?("push")].map! { (it && 1) || 0 } }
  rescue Octokit::NotFound, Octokit::InvalidRepository
    nil
  end
end
