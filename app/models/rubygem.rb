# frozen_string_literal: true

class Rubygem < ApplicationRecord # rubocop:disable Metrics/ClassLength
  include Patterns
  include RubygemSearchable

  # The user pushing this gem, when available (set by Pusher). Used to let an
  # existing owner bypass the typo protection for their own gems. Not persisted.
  attr_accessor :pushed_by

  # The organization a new gem's spec claims via rubygems_organization metadata
  # and the user claiming it on that organization's behalf (set by Pusher once
  # the claim is authorized). The gem is only assigned to the organization
  # after it saves, so reserved prefix validation reads these. Not persisted.
  attr_reader :claimed_organization, :claimed_by

  def claim_for_organization(organization, by:)
    @claimed_organization = organization
    @claimed_by = by
  end

  has_many :ownerships, -> { confirmed }, dependent: :destroy, inverse_of: :rubygem
  has_many :ownerships_including_unconfirmed, dependent: :destroy, class_name: "Ownership"
  has_many :owners, through: :ownerships, source: :user
  has_many :owners_including_unconfirmed, through: :ownerships_including_unconfirmed, source: :user
  has_many :push_notifiable_owners, ->(gem) { gem.owners.push_notifiable_owners }, through: :ownerships, source: :user
  has_many :ownership_notifiable_owners, ->(gem) { gem.owners.ownership_notifiable_owners }, through: :ownerships, source: :user
  has_many :subscriptions, dependent: :destroy
  has_many :subscribers, through: :subscriptions, source: :user
  has_many :versions, dependent: :destroy, validate: false
  has_one :latest_version, -> { latest.order(:position) }, class_name: "Version", inverse_of: :rubygem
  has_many :advisories, primary_key: :name, foreign_key: :rubygem_name, inverse_of: :rubygem
  has_many :web_hooks, dependent: :destroy
  has_one :linkset, dependent: :destroy, inverse_of: :rubygem
  has_one :gem_download, -> { where(version_id: 0) }, inverse_of: :rubygem
  has_many :audits, as: :auditable, inverse_of: :auditable
  has_many :link_verifications, as: :linkable, inverse_of: :linkable, dependent: :destroy
  has_many :oidc_rubygem_trusted_publishers, class_name: "OIDC::RubygemTrustedPublisher", inverse_of: :rubygem, dependent: :destroy
  has_many :incoming_dependencies, -> { where(versions: { indexed: true, position: 0 }) }, class_name: "Dependency", inverse_of: :rubygem
  has_many :reverse_dependencies, through: :incoming_dependencies, source: :version_rubygem
  has_many :reverse_development_dependencies, -> { merge(Dependency.development) }, through: :incoming_dependencies, source: :version_rubygem
  has_many :reverse_runtime_dependencies, -> { merge(Dependency.runtime) }, through: :incoming_dependencies, source: :version_rubygem

  def unique_reverse_dependencies
    Rubygem.where(
      id: Dependency.where(rubygem_id: id)
        .joins(:version)
        .where(versions: { indexed: true, position: 0 })
        .select("versions.rubygem_id")
    )
  end

  def unique_reverse_development_dependencies
    Rubygem.where(
      id: Dependency.development.where(rubygem_id: id)
        .joins(:version)
        .where(versions: { indexed: true, position: 0 })
        .select("versions.rubygem_id")
    )
  end

  def unique_reverse_runtime_dependencies
    Rubygem.where(
      id: Dependency.runtime.where(rubygem_id: id)
        .joins(:version)
        .where(versions: { indexed: true, position: 0 })
        .select("versions.rubygem_id")
    )
  end

  belongs_to :organization, optional: true

  # needs to come last so its dependent: :destroy works, since yanking a version
  # will create an event
  include Events::Recordable

  has_one :most_recent_version, lambda {
    from(Version.unscoped.not_staged.order(:rubygem_id).most_recent_first.select(Arel.sql("DISTINCT ON (versions.rubygem_id) versions.*")), :versions)
  }, class_name: "Version", inverse_of: :rubygem

  validates :name,
    length: { maximum: Gemcutter::MAX_FIELD_LENGTH },
    presence: true,
    uniqueness: { case_sensitive: false },
    name_format: true,
    reserved_prefix: true,
    if: :needs_name_validation?
  validate :reserved_names_exclusion, if: :needs_name_validation?
  validate :protected_gem_typo, on: :create, unless: -> { Array(validation_context).include?(:typo_exception) }

  after_create :update_unresolved
  # TODO: Remove this once we move to GemDownload only
  after_create :create_gem_download
  before_destroy :lock_version_writes!, prepend: true
  before_destroy :mark_unresolved

  MFA_RECOMMENDED_THRESHOLD = 165_000_000
  MFA_REQUIRED_THRESHOLD = 180_000_000

  scope :mfa_recommended, -> { joins(:gem_download).where("gem_downloads.count > ?", MFA_RECOMMENDED_THRESHOLD) }
  scope :mfa_required, -> { joins(:gem_download).where("gem_downloads.count > ?", MFA_REQUIRED_THRESHOLD) }

  def create_gem_download
    GemDownload.create!(count: 0, rubygem_id: id, version_id: 0)
  end

  scope :with_versions, lambda {
    where(indexed: true)
  }

  scope :without_versions, lambda {
    where(indexed: false)
  }

  scope :with_one_version, lambda {
    select("rubygems.*")
      .joins(:versions)
      .group(column_names.map { |name| "rubygems.#{name}" }.join(", "))
      .having("COUNT(versions.id) = 1")
  }

  scope :name_is, lambda { |name|
    sensitive = where(name: name.strip).limit(1)
    return sensitive unless sensitive.empty?

    where("UPPER(name) = UPPER(?)", name.strip).limit(1)
  }

  scope :name_starts_with, lambda { |letter|
    where("UPPER(name) LIKE UPPER(?)", "#{letter}%")
  }

  scope :name_matches, lambda { |query|
    query.to_s.scan(Patterns::GEM_NAME_FILTER_TERM).reduce(all) do |gems, term|
      gems.where("rubygems.name ILIKE ?", "%#{sanitize_sql_like(term)}%")
    end
  }

  scope :total_count, lambda {
    with_versions.count
  }

  scope :latest, lambda { |limit = 5|
    with_one_version.order(created_at: :desc).limit(limit)
  }

  scope :downloaded, lambda { |limit = 5|
    with_versions.by_downloads.limit(limit)
  }

  scope :letter, lambda { |letter|
    name_starts_with(letter).by_name.with_versions
  }

  scope :by_name, lambda {
    order(name: :asc)
  }

  scope :by_downloads, lambda {
    joins(:gem_download).order("gem_downloads.count DESC")
  }

  scope :by_recently_published, lambda {
    order(Arel.sql("(SELECT MAX(versions.created_at) FROM versions " \
                   "WHERE versions.rubygem_id = rubygems.id AND versions.indexed) DESC NULLS LAST"))
  }

  # Orders a gem list by a user-chosen sort. Name breaks ties so equal counts or
  # dates still come back in a stable order.
  SORTS = %w[recent downloads name].freeze

  scope :sorted_by, lambda { |sort|
    case sort
    when "recent" then by_recently_published.by_name
    when "downloads" then by_downloads.by_name
    when "name" then by_name
    else raise ArgumentError, "unknown gem sort: #{sort.inspect}"
    end
  }

  scope :news, lambda { |days|
    joins(:latest_version)
      .where("versions.created_at BETWEEN ? AND ?", days.ago.in_time_zone, Time.zone.now)
      .group(:id)
      .order("MAX(versions.created_at) DESC")
  }

  scope :popular, lambda { |days|
    joins(:gem_download).order("MAX(gem_downloads.count) DESC").news(days)
  }

  # { rubygem_id => number of gems whose latest indexed release has a runtime
  # dependency on it }, highest first. The global version of
  # #unique_reverse_runtime_dependencies; it aggregates every latest release,
  # so it takes seconds on production data and callers should cache it.
  def self.most_depended_on_counts(limit = 5)
    Dependency.runtime
      .joins(:version)
      .where(versions: { indexed: true, position: 0 })
      .where(rubygem_id: with_versions.select(:id))
      .group(:rubygem_id)
      .order(Arel.sql("COUNT(DISTINCT versions.rubygem_id) DESC"), :rubygem_id)
      .limit(limit)
      .distinct
      .count("versions.rubygem_id")
  end

  def self.letterize(letter)
    /\A[A-Za-z]\z/.match?(letter) ? letter.upcase : "A"
  end

  def self.current_rubygems_release
    rubygem = find_by(name: "rubygems-update")
    rubygem && rubygem.versions.release.indexed.latest.first
  end

  def all_errors(version = nil)
    [self, linkset, version].compact.flat_map do |ar|
      ar.errors.full_messages
    end.join(", ")
  end

  has_many :public_versions, -> { by_position.published }, class_name: "Version", inverse_of: :rubygem
  has_many :public_versions_for_dependencies, lambda {
    order(:rubygem_id).by_position.published.select(:rubygem_id, :full_name, :number, :platform)
  }, class_name: "Version", inverse_of: :rubygem

  def public_versions_with_extra_version(extra_version = nil)
    positions = versions.published.reorder(:position).distinct.limit(5).pluck(:position) | [extra_version&.position].compact
    version_ids = versions.published.where(position: positions).pluck(:id) | [extra_version&.id].compact
    versions.where(id: version_ids).by_display_order.to_a
  end

  # NB: this intentionally does not default the platform to ruby.
  # Without platform, finds the most recent version by (position, created_at) ignoring platform.
  def find_public_version(number, platform = nil, ruby_abi = nil)
    if platform
      public_versions.find_by(number:, platform:, ruby_abi:)
    else
      public_versions.find_by(number:, ruby_abi:)
    end
  end

  def public_version_payload(number, platform = nil, ruby_abi = nil)
    version = find_public_version(number, platform, ruby_abi)
    payload(version).merge!(version.as_json) if version
  end

  def find_version!(number:, platform:, ruby_abi: nil)
    platform = platform.presence || "ruby"
    versions.find_by!(number: number, platform: platform, ruby_abi: ruby_abi)
  end

  def find_version_by_slug!(slug)
    full_name = "#{name}-#{slug}"
    versions.not_staged.find_by!(full_name: full_name)
  end

  def hosted?
    versions.count.nonzero?
  end

  def unowned?
    ownerships.none? && !owned_by_organization?
  end

  def indexed_versions?
    versions.indexed.any?
  end

  def previously_published?
    versions.indexed
      .or(versions.where(status: Version::YANKED))
      .or(versions.where.not(yanked_at: nil))
      .exists? ||
      Deletion.exists?(rubygem: name)
  end

  def owned_by?(user)
    return false unless user
    ownerships.exists?(user_id: user.id) || (owned_by_organization? && user_authorized_for_organization?(user))
  end

  def owned_by_with_role?(user, minimum_required_role)
    return false if user.blank?
    ownerships.user_with_minimum_role(user, minimum_required_role).exists?
  rescue KeyError
    false
  end

  def unconfirmed_ownerships
    ownerships_including_unconfirmed.unconfirmed
  end

  def unconfirmed_ownership?(user)
    unconfirmed_ownerships.exists?(user: user)
  end

  def to_s
    most_recent_version&.to_title || name
  end

  def downloads
    gem_download&.count || 0
  end

  def links(version = most_recent_version)
    Links.new(self, version)
  end

  def payload(version = most_recent_version, protocol = Gemcutter::PROTOCOL, host_with_port = Gemcutter::HOST) # rubocop:disable Metrics/MethodLength
    versioned_links = links(version)
    deps = version.dependencies.to_a.select(&:rubygem)
    {
      "name"               => name,
      "downloads"          => downloads,
      "version"            => version.number,
      "version_created_at" => version.created_at,
      "version_downloads"  => version.downloads_count,
      "platform"           => version.platform,
      "ruby_abi"           => version.ruby_abi,
      "authors"            => version.authors,
      "info"               => version.info,
      "licenses"           => version.licenses,
      "metadata"           => version.metadata,
      "yanked"             => version.yanked?,
      "sha"                => version.sha256_hex,
      "spec_sha"           => version.spec_sha256_hex,
      "project_uri"        => "#{protocol}://#{host_with_port}/gems/#{name}",
      "gem_uri"            => "#{protocol}://#{host_with_port}/gems/#{version.gem_file_name}",
      "homepage_uri"       => versioned_links.homepage_uri,
      "wiki_uri"           => versioned_links.wiki_uri,
      "documentation_uri"  => versioned_links.documentation_uri,
      "mailing_list_uri"   => versioned_links.mailing_list_uri,
      "source_code_uri"    => versioned_links.source_code_uri,
      "bug_tracker_uri"    => versioned_links.bug_tracker_uri,
      "changelog_uri"      => versioned_links.changelog_uri,
      "funding_uri"        => versioned_links.funding_uri,
      "dependencies"       => {
        "development" => deps.select { |r| r.scope == "development" },
        "runtime"     => deps.select { |r| r.scope == "runtime" }
      }
    }
  end

  delegate :as_json, :to_yaml, to: :payload

  def to_xml(options = {})
    payload.to_xml(options.merge(root: "rubygem"))
  end

  def slug
    name.remove(/[^#{Patterns::ALLOWED_CHARACTERS}]/o)
  end

  # An existing gem under a reserved prefix can't be taken over, even by the
  # reserving organization, because takeover pushes ignore organization metadata.
  def pushable?
    new_record? || (
      versions.indexed.or(versions.pushing).or(versions.staged).none? &&
      not_protected? &&
      !reserved_name? &&
      !reserved_prefix?
    )
  end

  def reserved_name?
    GemNameReservation.reserved?(name) if name.present?
  end

  def reserved_prefix?
    PrefixReservation.reserved?(name) if name.present?
  end

  def create_ownership(user)
    Ownership.create_confirmed(self, user, user) if unowned?
  end

  def update_attributes_from_gem_specification!(version, spec)
    Rubygem.transaction do
      # save! can write the gem row (a name case change) and autosave versions.
      # Acquire the lock before either write, not just in Version's callback.
      lock_version_writes!
      save!
      version.update_attributes_from_gem_specification!(spec)
      version.update_dependencies!(spec)
    end
  end

  def versions_count
    versions.not_staged.count
  end

  def yanked_versions?
    versions.yanked.exists?
  end

  def lock_version_writes!
    return if new_record?

    Rubygem.advisory_xact_lock!("rubygem_version_reorder", id)
  end

  # Keep the lock at this public boundary too: direct callers must serialize
  # with saves and destroys. Transaction-level advisory locks are reentrant.
  def reorder_versions
    transaction do
      lock_version_writes!

      versions_of_platforms = versions.release.indexed.group_by { |version| [version.platform, version.ruby_abi] }
      latest_version_ids = versions_of_platforms.values.map do |platform_versions|
        platform_versions.max_by { |version| [version.to_gem_version, version.latest? ? 1 : 0] }.id
      end

      bulk_reorder_versions
      Version.default_scoped.where(id: latest_version_ids).update_all(latest: true)
    end
  end

  def refresh_indexed!
    update!(indexed: versions.indexed.any?)
  end

  def disown
    ownerships_including_unconfirmed.includes(:user, api_key_rubygem_scopes: :api_key).destroy_all

    oidc_rubygem_trusted_publishers.find_each(&:delete)
    oidc_rubygem_trusted_publishers.clear
    update!(organization: nil) if organization_id
  end

  def find_or_initialize_version_from_spec(spec)
    version = versions.find_or_initialize_by(number: spec.version.to_s,
                                             platform: spec.original_platform.to_s,
                                             gem_platform: spec.platform.to_s,
                                             ruby_abi: nil)
    version.rubygem = self
    version
  end

  # returns days left before the reserved namespace will be released
  # 100 + 1 days are added so that last_protected_day / 1.day = 1
  def protected_days
    days = (updated_at - 101.days.ago).to_i / 1.day
    days.positive? ? days : 0
  end

  def release_reserved_namespace!
    update_attribute(:updated_at, 101.days.ago)
  end

  def metadata_mfa_required?
    latest_version&.rubygems_metadata_mfa_required?
  end

  def mfa_requirement_satisfied_for?(user)
    user.mfa_enabled? || !metadata_mfa_required?
  end

  def version_manifest(number, platform = nil, content_address: nil)
    VersionManifest.new(gem: name, number: number, platform: platform, content_address: content_address)
  end

  def file_content(fingerprint)
    RubygemContents.new(gem: name).get(fingerprint)
  end

  def yank_versions!(version_id: nil, force: false)
    security_user = User.security_user
    versions_to_yank = version_id ? versions.where(id: version_id) : versions

    versions_to_yank.indexed.find_each do |version|
      security_user.deletions.create!(version: version, force:)
    end
    versions_to_yank.staged.find_each(&:discard_staged!)
  end

  def linkable_verification_uri
    URI.join("https://rubygems.org/gems/", name)
  end

  def owned_by_organization?
    organization.present?
  end

  private

  # a gem namespace is not protected if it is
  # updated(yanked) in more than 100 days or it is created in last 30 days
  def not_protected?
    updated_at < 100.days.ago || created_at > 30.days.ago
  end

  def needs_name_validation?
    new_record? || name_changed?
  end

  def reserved_names_exclusion
    return unless reserved_name?
    errors.add :name, "'#{name}' is a reserved gem name."
  end

  def protected_gem_typo
    gem_typo = GemTypo.new(name, pushed_by: pushed_by)

    return unless gem_typo.protected_typo?
    errors.add :name, "'#{name}' is too similar to an existing gem named '#{gem_typo.protected_gem}'"
  end

  def update_unresolved
    Dependency.where(unresolved_name: name).find_each do |dependency|
      dependency.update_resolved(self)
    end
  end

  def mark_unresolved
    Dependency.mark_unresolved_for(self)
  end

  def bulk_reorder_versions
    version_numbers = reload.versions.not_staged.pluck(:id, :number)
    return if version_numbers.empty?
    # Equal versions spelled differently, such as 1.0 and 1.0.0 on different
    # platforms, share a position, like builds of the same number do.
    numbers = version_numbers.to_h { |_, number| [number, Gem::Version.new(number)] }
    ranked = numbers.values.sort.reverse.map(&:canonical_segments).uniq
    position_by_segments = ranked.each_with_index.to_h

    ids = []
    positions = []
    version_numbers.each do |version_id, number|
      ids << version_id
      positions << position_by_segments.fetch(numbers.fetch(number).canonical_segments)
    end

    update_query = ["update versions set position = positions_data.position, latest = false
      from (select unnest(array[?]) as id, unnest(array[?]) as position) as positions_data
      where versions.id = positions_data.id
        and (versions.position IS DISTINCT FROM positions_data.position OR versions.latest IS DISTINCT FROM false)", ids, positions]

    sanitized_query = ActiveRecord::Base.send(:sanitize_sql_array, update_query)
    ActiveRecord::Base.connection.execute(sanitized_query)
  end

  def user_authorized_for_organization?(user)
    organization.memberships.exists?(user: user)
  end
end
