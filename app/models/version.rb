# frozen_string_literal: true

require "digest/sha2"

class Version < ApplicationRecord # rubocop:disable Metrics/ClassLength
  RUBYGEMS_IMPORT_DATE = Date.parse("2009-07-25")
  DEFAULT_CONTENT_ADDRESS_LENGTH = 8
  CONTENT_ADDRESS_FORMAT = /\A[0-9a-f]{#{DEFAULT_CONTENT_ADDRESS_LENGTH},64}\z/
  CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION = ">= 4.1.0.a"
  PUSH_GRACE_PERIOD = 10.minutes
  STAGED_EXPIRY = 7.days
  PUSHING = "pushing"
  STAGED = "staged"
  PUBLISHED = "published"
  YANKED = "yanked"
  STATUSES = [PUSHING, STAGED, PUBLISHED, YANKED].freeze

  belongs_to :rubygem, touch: true, counter_cache: true
  has_many :dependencies, lambda {
                            order(Rubygem.arel_table["name"].asc).includes(:rubygem).references(:rubygem)
                          }, dependent: :destroy, inverse_of: "version"
  has_many :audits, as: :auditable, inverse_of: :auditable, dependent: :nullify
  has_one :gem_download, inverse_of: :version, dependent: :destroy
  belongs_to :pusher, class_name: "User", inverse_of: :pushed_versions, optional: true
  belongs_to :pusher_api_key, class_name: "ApiKey", inverse_of: :pushed_versions, optional: true
  has_one :deletion, dependent: :delete, inverse_of: :version, required: false
  has_one :yanker, through: :deletion, source: :user, inverse_of: :yanked_versions, required: false
  has_many :attestations, dependent: :destroy, inverse_of: :version

  before_validation :set_canonical_number, if: :number_changed?
  before_validation :content_addressify!
  before_validation :full_nameify!
  before_validation :gem_full_nameify!
  # Metadata-only saves also write link verifications and touch the gem row.
  before_save :serialize_indexed_writes_per_gem, prepend: true
  before_save :create_link_verifications, if: :metadata_changed?
  before_save :update_prerelease, if: :number_changed?
  # TODO: Remove this once we move to GemDownload only
  after_create :create_gem_download, unless: :staged?
  after_create :record_push_event, unless: :staged?
  before_destroy :serialize_indexed_writes_per_gem, prepend: true
  after_save :announce_publication, if: :became_installable?
  after_save :reorder_versions, if: -> { saved_change_to_indexed? || saved_change_to_id? }
  after_save :enqueue_web_hook_jobs, if: -> { saved_change_to_indexed? && (!saved_change_to_id? || indexed?) }
  after_save :refresh_rubygem_indexed, if: -> { saved_change_to_indexed? || saved_change_to_id? }

  serialize :licenses, coder: YAML
  serialize :requirements, coder: YAML
  serialize :cert_chain, coder: CertificateChainSerializer

  validates :number, length: { maximum: Gemcutter::MAX_FIELD_LENGTH }, format: { with: Patterns::VERSION_PATTERN }
  validates :platform, length: { maximum: Gemcutter::MAX_FIELD_LENGTH }, format: { with: Patterns::NAME_PATTERN }
  validates :gem_platform, length: { maximum: Gemcutter::MAX_FIELD_LENGTH }, format: { with: Patterns::NAME_PATTERN },
            if: -> { validation_context == :create || gem_platform_changed? }
  validates :full_name, presence: true, uniqueness: { case_sensitive: false },
            if: -> { validation_context == :create || full_name_changed? }
  validates :gem_full_name, presence: true, uniqueness: { case_sensitive: false },
            if: -> { validation_context == :create || gem_full_name_changed? }
  validates :rubygem, presence: true
  validates :licenses, length: { maximum: Gemcutter::MAX_FIELD_LENGTH }, allow_blank: true
  validates :required_rubygems_version, :required_ruby_version, length: { maximum: Gemcutter::MAX_FIELD_LENGTH },
    gem_requirements: true, allow_blank: true
  validates :description, :summary, :authors, :requirements, :cert_chain,
    length: { minimum: 0, maximum: Gemcutter::MAX_TEXT_FIELD_LENGTH },
    allow_blank: true
  validates :sha256, :spec_sha256, format: { with: Patterns::BASE64_SHA256_PATTERN }, allow_nil: true

  validates :number, :platform, :gem_platform, :full_name, :gem_full_name, :canonical_number,
    name_format: { requires_letter: false },
    if: -> { validation_context == :create || number_changed? || platform_changed? },
    presence: true

  validates :sha256, presence: true, if: :content_addressable?
  validates :content_address, format: { with: CONTENT_ADDRESS_FORMAT }, allow_nil: true
  validates :content_address, absence: true, unless: :content_addressable?
  validates :ruby_abi, format: { with: /\A\d+\.\d+\z/ }, allow_nil: true
  validates :ruby_abi, absence: true, unless: :platformed?
  validates :status, inclusion: { in: STATUSES }, allow_nil: true
  validate :content_addressable_required_rubygems_version, if: :content_addressable?

  validate :unique_canonical_number, on: :create
  validate :platform_and_number_are_unique, on: :create
  validate :gem_platform_and_number_are_unique, on: :create
  validate :original_platform_resolves_to_gem_platform, on: %i[create platform_changed? gem_platform_changed?]
  validate :authors_format, on: :create
  validate :metadata_links_format, if: -> { validation_context == :create || metadata_changed? }
  validate :metadata_attribute_length
  validate :no_dashes_in_version_number, on: :create

  class AuthorType < ActiveModel::Type::String
    def cast_value(value)
      if value.is_a?(Array)
        value.join(", ")
      else
        super
      end
    end
  end
  attribute :authors, AuthorType.new

  def create_gem_download
    GemDownload.create!(count: 0, rubygem_id: rubygem_id, version_id: id)
  end

  def self.reverse_dependencies(name)
    joins(dependencies: :rubygem)
      .indexed
      .where(rubygems_dependencies: { name: name })
  end

  def self.reverse_runtime_dependencies(name)
    reverse_dependencies(name)
      .merge(Dependency.runtime)
  end

  def self.reverse_development_dependencies(name)
    reverse_dependencies(name)
      .merge(Dependency.development)
  end

  def self.owned_by(user)
    where(rubygem_id: user.rubygem_ids)
  end

  def self.subscribed_to_by(user)
    where(rubygem_id: user.subscribed_gem_ids)
      .by_created_at
  end

  def self.created_after(time)
    where(arel_table[:created_at].gt(Arel::Nodes::BindParam.new(time)))
  end

  def self.latest
    where(latest: true)
  end

  # The newest release on any platform first. Each platform's newest release
  # is marked latest, and a Ruby release wins a tie with a platform release of
  # the same number. Without a latest release, an indexed version wins and
  # the ID tie-breaker is preserved.
  def self.most_recent_first
    release_number = "CASE WHEN #{quoted_table_name}.number ~ '^[0-9]+(\\.[0-9]+)*$' " \
                     "THEN string_to_array(regexp_replace(#{quoted_table_name}.number, '(\\.0+)+$', ''), '.')::numeric[]::text " \
                     "ELSE #{quoted_table_name}.number END"
    canonical_position = Arel.sql("MIN(#{quoted_table_name}.position) OVER " \
                                  "(PARTITION BY #{quoted_table_name}.rubygem_id, #{release_number})")
    order(
      Arel.sql("CASE WHEN #{quoted_table_name}.latest THEN 0 ELSE 1 END"),
      Arel.sql("CASE WHEN #{quoted_table_name}.indexed THEN 0 ELSE 1 END"),
      canonical_position,
      Arel.sql("CASE WHEN #{quoted_table_name}.latest AND #{quoted_table_name}.platform = 'ruby' THEN 0 ELSE 1 END"),
      id: :desc
    )
  end

  def self.most_recent_per_rubygem
    for_gem = unscoped.not_staged.where(arel_table[:rubygem_id].eq(Rubygem.arel_table[:id]))
    by_position = for_gem.order(position: :asc, id: :desc).select(:id).limit(1)
    version_id = Arel::Nodes::NamedFunction.new(
      "COALESCE",
      [for_gem.latest.most_recent_first.select(:id).limit(1).arel, by_position.indexed.arel, by_position.arel]
    )

    version_columns = (column_names - ["rubygem_id"]).map { |name| arel_table[name] }
    join_versions = arel_table.create_join(arel_table, arel_table.create_on(arel_table[:id].eq(version_id)))
    subquery = Rubygem.unscoped.joins(join_versions).select(Rubygem.arel_table[:id].as("rubygem_id"), *version_columns)

    from(subquery, table_name)
  end

  def self.with_provenance
    where(id: Attestation.select(:version_id))
  end

  def self.prerelease
    where(prerelease: true)
  end

  def self.release
    where(prerelease: false)
  end

  def self.indexed
    where(indexed: true)
  end

  def self.yanked
    where(indexed: false).where("status IS NULL OR status = ?", YANKED)
  end

  def self.pushing
    where(indexed: false, yanked_at: nil)
      .where("status = ? OR (status IS NULL AND created_at >= ?)", PUSHING, PUSH_GRACE_PERIOD.ago)
  end

  def self.staged
    where(status: STAGED)
  end

  def self.not_staged
    where("versions.status IS DISTINCT FROM ?", STAGED)
  end

  def self.by_position
    order(:position)
  end

  def self.by_display_order
    reorder(:position)
      .order(Arel.sql("CASE WHEN platform = 'ruby' THEN 0 ELSE 1 END ASC"))
      .order(:platform)
      .order(Arel.sql("CASE WHEN ruby_abi IS NULL THEN 0 ELSE 1 END ASC"))
      .order(Arel.sql("string_to_array(ruby_abi, '.')::int[] DESC NULLS FIRST"))
      .order(:content_address)
      .order(created_at: :desc, id: :desc)
  end

  def self.by_created_at
    order(created_at: :desc)
  end

  def self.rows_for_index
    joins(:rubygem)
      .indexed
      .release
      .where(ruby_abi: nil)
      .order("rubygems.name asc, position desc")
      .pluck("rubygems.name", :number, :platform)
  end

  def self.rows_for_latest_index
    joins(:rubygem)
      .indexed
      .latest
      .where(ruby_abi: nil)
      .order("rubygems.name asc, position desc")
      .pluck("rubygems.name", :number, :platform)
  end

  def self.rows_for_prerelease_index
    joins(:rubygem)
      .indexed
      .prerelease
      .where(ruby_abi: nil)
      .order("rubygems.name asc, position desc")
      .pluck("rubygems.name", :number, :platform)
  end

  # This method returns the new versions for brand new rubygems
  def self.new_pushed_versions(limit = 5)
    subquery = <<~SQL.squish
      versions.rubygem_id IN (SELECT versions.rubygem_id FROM versions
        GROUP BY versions.rubygem_id HAVING COUNT(versions.rubygem_id) = 1
        ORDER BY versions.rubygem_id DESC LIMIT :limit)
    SQL

    where(subquery, limit: limit).by_created_at
  end

  def self.just_updated(limit = 5)
    indexed
      .where(
        "EXISTS (SELECT 1 FROM versions other_versions " \
        "WHERE other_versions.rubygem_id = versions.rubygem_id " \
        "AND other_versions.indexed = TRUE OFFSET 1)"
      )
      .by_created_at
      .limit(limit)
  end

  def self.published
    indexed.by_created_at
  end

  def self.rubygem_name_for(full_name)
    not_staged.find_by(full_name: full_name)&.rubygem&.name
  end

  # id is added to ORDER to return stable results for gems pushed at the same time
  def self.created_between(start_time, end_time)
    where(created_at: start_time..end_time).order(:created_at, :id)
  end

  def self.pushed_with_trusted_publishing
    joins(:pusher_api_key).merge(ApiKey.trusted_publisher)
  end

  def self.pushed_without_trusted_publishing
    left_joins(:pusher_api_key).merge(ApiKey.not_trusted_publisher.or(where(pusher_api_key: nil).only(:where)))
  end

  def self.with_attestations
    where.associated(:attestations)
  end

  def self.without_attestations
    where.missing(:attestations)
  end

  def platformed?
    Version.platformed?(platform)
  end

  delegate :reorder_versions, to: :rubygem

  def authored_at
    return built_at if rely_on_built_at?

    created_at
  end

  # Originally used to prevent showing misidentified dates for gems predating RubyGems,
  # this method also covers cases where a Gem::Specification date is obviously invalid due to build-time considerations.
  def rely_on_built_at?
    return false if created_at.to_date != RUBYGEMS_IMPORT_DATE

    built_at && built_at <= RUBYGEMS_IMPORT_DATE
  end

  def self.oldest_authored_at
    minimum(
      <<~SQL.squish
        CASE WHEN DATE(created_at) = '#{RUBYGEMS_IMPORT_DATE}'
            AND built_at <= created_at THEN
            built_at
        ELSE
            created_at
        END
      SQL
    )
  end

  def refresh_rubygem_indexed
    rubygem.refresh_indexed!
  end

  def previous_and_next_in_display_order
    return [nil, nil] if id.nil? || rubygem_id.nil?

    gem_versions = Version.where(rubygem_id: rubygem_id).not_staged
    candidates = gem_versions
      .with(
        current_version: gem_versions.where(id: id).select(:position),
        next_position: gem_versions.where("position < (SELECT position FROM current_version)")
          .order(position: :desc).limit(1).select(:position),
        previous_position: gem_versions.where("position > (SELECT position FROM current_version)")
          .order(position: :asc).limit(1).select(:position),
        max_position: gem_versions.where.not(position: nil)
          .where("(SELECT position FROM current_version) IS NULL AND EXISTS (SELECT 1 FROM current_version)")
          .order(position: :desc).limit(1).select(:position)
      )
      .where(
        "position IN ((SELECT position FROM current_version), (SELECT position FROM next_position), " \
        "(SELECT position FROM previous_position), (SELECT position FROM max_position)) " \
        "OR (position IS NULL AND EXISTS (SELECT 1 FROM current_version) AND NOT EXISTS (SELECT 1 FROM previous_position))"
      )
      .by_display_order
      .to_a

    current_index = candidates.index { |version| version.id == id }
    return [nil, nil] unless current_index

    previous_version = candidates[current_index + 1]
    next_version = current_index.positive? ? candidates[current_index - 1] : nil

    [previous_version, next_version]
  end

  def yanked?
    return !indexed if status.nil?

    status == YANKED
  end

  def staged?
    status == STAGED
  end

  def cert_chain_valid_not_before
    cert_chain.map(&:not_before).max
  end

  def cert_chain_valid_not_after
    cert_chain.map(&:not_after).min
  end

  def signature_expired?
    return false unless (expiration_time = cert_chain_valid_not_after)
    expiration_time < Time.now.utc
  end

  def size
    self[:size] || "N/A"
  end

  def byte_size
    self[:size]
  end

  def byte_size=(size)
    self[:size] = size.to_i
  end

  def info
    [description, summary, "This rubygem does not have a description or summary."].find(&:present?)
  end

  def update_attributes_from_gem_specification!(spec)
    update!(
      authors: spec.authors,
      description: spec.description,
      summary: spec.summary,
      licenses: spec.licenses,
      metadata: spec.metadata || {},
      requirements: spec.requirements,
      built_at: spec.date,
      required_rubygems_version: spec.required_rubygems_version.to_s,
      required_ruby_version: spec.required_ruby_version.to_s
    )
  end

  def update_dependencies!(spec)
    spec.dependencies.each do |dependency|
      dependencies.create!(gem_dependency: dependency)
    rescue ActiveRecord::RecordInvalid => e
      # ActiveRecord can't chain a nested error here, so we have to add and reraise
      e.record.errors.errors.each do |error|
        errors.import(error, attribute: "dependency.#{error.attribute}")
      end
      raise
    end
  end

  def platform_as_number
    if platformed?
      0
    else
      1
    end
  end

  def <=>(other)
    self_version  = to_gem_version
    other_version = other.to_gem_version

    if self_version == other_version
      platform_as_number <=> other.platform_as_number
    else
      self_version <=> other_version
    end
  end

  def slug
    full_name.delete_prefix("#{rubygem.name}-")
  end

  def display_id
    return "#{number}-#{content_address}" if content_addressable?

    number
  end

  def downloads_count
    gem_download&.count || 0
  end

  def payload
    {
      "authors"                    => authors,
      "built_at"                   => built_at,
      "created_at"                 => created_at,
      "description"                => description,
      "downloads_count"            => downloads_count,
      "metadata"                   => metadata,
      "number"                     => number,
      "summary"                    => summary,
      "platform"                   => platform,
      "rubygems_version"           => required_rubygems_version,
      "ruby_version"               => required_ruby_version,
      "prerelease"                 => prerelease,
      "ruby_abi"                   => ruby_abi,
      "licenses"                   => licenses,
      "requirements"               => requirements,
      "sha"                        => sha256_hex,
      "spec_sha"                   => spec_sha256_hex
    }
  end

  delegate :as_json, :to_yaml, to: :payload

  def to_xml(options = {})
    payload.to_xml(options.merge(root: "version"))
  end

  def to_s
    number
  end

  def to_title
    if content_addressable?
      "#{rubygem.name} (#{number}-#{content_address}, Platform: #{platform}, Ruby ABI #{ruby_abi})"
    elsif platformed?
      "#{rubygem.name} (#{number}-#{platform})"
    else
      "#{rubygem.name} (#{number})"
    end
  end

  def to_bundler(locked_version: false)
    if prerelease?
      modifier = locked_version ? "" : ">= "
      %(gem '#{rubygem.name}', '#{modifier}#{number}')
    elsif number[0] == "0"
      %(gem '#{rubygem.name}', '>= #{number}')
    else
      release = feature_release
      if release == Gem::Version.new(number)
        %(gem '#{rubygem.name}', '>= #{release}')
      else
        %(gem '#{rubygem.name}', '>= #{number}')
      end
    end
  end

  def to_gem_version
    Gem::Version.new(number)
  end

  def to_install
    command = "gem install #{rubygem.name}"
    latest = if prerelease
               rubygem.versions.by_position.prerelease.first
             else
               rubygem.most_recent_version
             end
    command << " -v #{number}" if latest != self
    command << " --pre" if prerelease
    command
  end

  def authors_array
    authors.split(",").flatten
  end

  def sha256_hex
    Version._sha256_hex(sha256) if sha256
  end

  def spec_sha256_hex
    Version._sha256_hex(spec_sha256) if spec_sha256
  end

  def self._sha256_hex(raw)
    raw.unpack1("m0").unpack1("H*")
  end

  def metadata_uri_set?
    Links::LINKS.any? { |_, long| metadata.key? long }
  end

  def rubygems_metadata_mfa_required?
    ActiveRecord::Type::Boolean.new.cast(metadata["rubygems_mfa_required"])
  end

  def prerelease?
    !!to_gem_version.prerelease?
  end
  alias prerelease prerelease?

  def manifest
    rubygem.version_manifest(number, platformed? ? platform : nil, content_address: content_address)
  end

  def gem_file_name
    "#{full_name}.gem"
  end

  def gem_storage_key
    "gems/#{gem_file_name}"
  end

  def spec_storage_key
    "quick/Marshal.4.8/#{full_name}.gemspec.rz"
  end

  def staged_gem_storage_key
    "staged/#{gem_file_name}"
  end

  def staged_spec_storage_key
    "staged/#{full_name}.gemspec.rz"
  end

  def discard_staged!
    rubygem.transaction do
      rubygem.lock_version_writes!
      reload
      discard_staged_upload!
    end
  end

  def discard_staged_upload!
    return unless staged?

    RubygemFs.instance.remove(staged_gem_storage_key, staged_spec_storage_key, gem_storage_key, spec_storage_key)
    destroy!
  end

  def publish_staged!
    rubygem.transaction do
      rubygem.lock_version_writes!
      reload
      publish_staged_upload!
    end
  rescue StandardError => e
    Rails.error.report(e, handled: true)
    cleanup_failed_publish
    :failed
  end

  def remove_staged_public_keys!
    remove_public_keys_if_still_staged
  end

  def remove_public_keys_if_still_staged
    rubygem.transaction do
      rubygem.lock_version_writes!
      reload
      RubygemFs.instance.remove(gem_storage_key, spec_storage_key) if staged?
    end
  rescue ActiveRecord::RecordNotFound
    nil
  end

  def cleanup_failed_publish
    remove_public_keys_if_still_staged
  rescue RubygemFs::S3::DeleteError => e
    Rails.error.report(e, handled: true)
    RemoveStagedPublicKeysJob.perform_later(version: self)
  end

  def publish_staged_upload!
    return :not_staged unless staged?

    gem_body = RubygemFs.instance.get(staged_gem_storage_key)
    spec_body = RubygemFs.instance.get(staged_spec_storage_key)
    return :mismatch unless staged_bytes_match?(gem_body, sha256) && staged_bytes_match?(spec_body, spec_sha256)

    RubygemFs.instance.store(gem_storage_key, gem_body, checksum_sha256: sha256, metadata: gem_object_metadata)
    RubygemFs.instance.store(spec_storage_key, spec_body, checksum_sha256: spec_sha256)
    AfterVersionWriteJob.new(version: self).perform(version: self)
    :published
  end
  private :discard_staged_upload!, :publish_staged_upload!, :remove_public_keys_if_still_staged, :cleanup_failed_publish

  def after_staged_publish!
    Fastly.purge(path: gem_storage_key)
    Fastly.purge(path: spec_storage_key)
    GemCachePurger.call(rubygem.name)
    Rstuf::AddJob.perform_later(version: self)
  end

  def gem_object_metadata
    {
      "gem" => rubygem.name, "version" => number, "platform" => platform,
      "surrogate-key" => "gem/#{rubygem.name}", "sha256" => sha256
    }
  end

  def staged_route_params
    { platform: platformed? ? platform : nil, ruby_abi: ruby_abi }
  end

  def content_addressable?
    platformed? && ruby_abi.present?
  end

  def self.ruby_abi_for(platform, required_ruby_version)
    return unless platformed?(platform)
    return if required_ruby_version.blank?

    requirements = Gem::Requirement.create(required_ruby_version.split(/\s*,\s*/)).requirements
    return unless requirements.one?

    operator, requirement_version = requirements.first
    return unless operator == "~>"

    segments = requirement_version.segments
    return unless segments.length == 3

    patch = segments[2]
    return unless patch.is_a?(Integer)
    return unless patch.zero?

    "#{segments[0]}.#{segments[1]}"
  rescue Gem::Requirement::BadRequirementError
    nil
  end

  def self.platformed?(platform)
    platform.present? && platform != "ruby"
  end

  private

  def content_addressable_required_rubygems_version
    return if meets_content_addressable_rubygems_floor?

    errors.add(:required_rubygems_version,
               "must be #{CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION} for content-addressable gems (set required_rubygems_version in the gemspec)")
  end

  def meets_content_addressable_rubygems_floor?
    floor = Gem::Requirement.new(CONTENT_ADDRESSABLE_REQUIRED_RUBYGEMS_VERSION)
    requirements = required_rubygems_version.presence&.split(/\s*,\s*/) || [">= 0"]
    requirement = Gem::Requirement.new(requirements)

    requirement.requirements.any? do |operator, required_version|
      [">=", "~>", "=", ">"].include?(operator) && floor.satisfied_by?(required_version)
    end
  rescue Gem::Requirement::BadRequirementError
    false
  end

  def serialize_indexed_writes_per_gem
    rubygem&.lock_version_writes!
  end

  def update_prerelease
    self[:prerelease] = prerelease
  end

  def platform_and_number_are_unique
    return unless Version.exists?(rubygem_id: rubygem_id, number: number, platform: platform, ruby_abi: ruby_abi)

    message = if ruby_abi.present?
                "A version already exists with this number, platform and Ruby ABI."
              else
                "A version already exists with this number or platform."
              end

    errors.add(:base, message)
  end

  def gem_platform_and_number_are_unique
    platforms = Version.where(rubygem_id: rubygem_id, number: number, gem_platform: gem_platform, ruby_abi: ruby_abi).pluck(:platform)
    return if platforms.empty?

    message = if ruby_abi.present?
                "A version already exists with this number, Ruby ABI and resolved platform #{platforms}"
              else
                "A version already exists with this number and resolved platform #{platforms}"
              end
    errors.add(:base, message)
  end

  def original_platform_resolves_to_gem_platform
    resolved = Gem::Platform.new(platform).to_s
    return if gem_platform == resolved
    errors.add(:base, "The original platform #{platform} does not resolve the platform #{gem_platform} (instead it is #{resolved})")
  end

  def authors_format
    authors = authors_before_type_cast
    return unless authors
    string_authors = authors.is_a?(Array) && authors.grep(String)
    return unless string_authors.blank? || string_authors.size != authors.size
    errors.add :authors, "must be an Array of Strings"
  end

  def full_nameify!
    return if rubygem.nil?
    self.full_name = platform_identity(platform)
  end

  def gem_full_nameify!
    return if gem_platform.blank?
    return if rubygem.nil?

    self.gem_full_name = platform_identity(gem_platform)
  end

  def content_addressify!
    return if rubygem.nil?
    return unless content_addressable?
    return if sha256.blank?

    self.content_address ||= generate_content_address
  end

  def generate_content_address
    digest = sha256_hex
    raise ArgumentError, "Could not generate unique content-address" if digest.blank?

    (DEFAULT_CONTENT_ADDRESS_LENGTH..digest.length).each do |length|
      candidate = digest.first(length)
      identity = "#{rubygem.name}-#{number}-#{candidate}"
      return candidate unless Version.where(full_name: identity).where.not(id: id).exists?
    end

    raise ArgumentError, "Could not generate unique content-address"
  end

  def content_addressed_full_name
    "#{rubygem.name}-#{number}-#{content_address}"
  end

  def platform_identity(platform_value)
    return content_addressed_full_name if content_addressable? && content_address.present?

    identity = "#{rubygem.name}-#{number}"
    identity << "-#{platform_value}" unless platform_value == "ruby"
    identity
  end

  def set_canonical_number
    return unless Gem::Version.correct?(number)
    self.canonical_number = to_gem_version.canonical_segments.join(".")
  end

  def feature_release
    feature_version = to_gem_version.release.segments[0, 2].join(".")
    Gem::Version.new(feature_version)
  end

  def metadata_links_format
    Links::LINKS.each_value do |link|
      url = metadata[link]
      next unless url
      next if Patterns::URL_VALIDATION_REGEXP.match?(url)
      errors.add(:metadata, "['#{link}'] does not appear to be a valid URL")
    end
  end

  def metadata_attribute_length
    return if metadata.blank?

    max_key_size = 128
    max_value_size = 1024
    metadata.each do |key, value|
      errors.add(:metadata, "metadata key ['#{key}'] is too large (maximum is #{max_key_size} bytes)") if key.size > max_key_size
      errors.add(:metadata, "metadata value ['#{value}'] is too large (maximum is #{max_value_size} bytes)") if value.size > max_value_size
      errors.add(:metadata, "metadata key is empty") if key.empty?
    end
  end

  def unique_canonical_number
    version = Version.find_by(canonical_number: canonical_number, rubygem_id: rubygem_id, platform: platform, ruby_abi: ruby_abi)
    errors.add(:canonical_number, "has already been taken. Existing version: #{version.number}") unless version.nil?
  end

  def no_dashes_in_version_number
    return unless number&.include?("-")
    errors.add(:number, "cannot contain a dash (it will be uninstallable)")
  end

  def create_link_verifications
    uris = metadata.values_at(*Links::LINKS.values).compact_blank.uniq
    verifications = rubygem.link_verifications.where(uri: uris).index_by(&:uri)
    uris.each do |uri|
      verification = verifications.fetch(uri) { rubygem.link_verifications.create_or_find_by!(uri:) }
      verification.retry_if_needed
    end
  end

  def became_installable?
    indexed? && status == PUBLISHED && saved_change_to_status&.first == STAGED
  end

  def announce_publication
    create_gem_download unless gem_download
    record_push_event
  end

  def record_push_event
    rubygem.record_event!(Events::RubygemEvent::VERSION_PUSHED, number: number, platform: platform, ruby_abi: ruby_abi,
      sha256: sha256_hex, pushed_by: pusher&.display_handle, version_gid: to_gid, actor_gid: pusher&.to_gid)
  end

  def enqueue_web_hook_jobs
    jobs = rubygem.web_hooks.or(WebHook.global).enabled
    jobs.find_each do |job|
      job.fire(Gemcutter::PROTOCOL, Gemcutter::HOST, self)
    end
  end

  def staged_bytes_match?(body, checksum)
    body.present? && Digest::SHA2.base64digest(body) == checksum
  end
end
