# frozen_string_literal: true

class Deletion < ApplicationRecord
  MAXIMUM_VERSION_AGE = 30.days
  MAXIMUM_DOWNLOADS = 100_000

  # we nullify the user when they delete their account
  belongs_to :user, optional: true

  belongs_to :version, inverse_of: :deletion

  validates :user, presence: true, on: :create
  validates :rubygem, :number, presence: true
  validates :version, presence: true
  validate :version_is_indexed, on: :create
  validate :eligibility, on: :create
  validate :metadata_matches_version

  before_validation :record_metadata
  before_create :serialize_version_writes
  after_create :remove_from_index, :set_yanked_info_checksum
  after_create :record_yank_event
  after_destroy :record_unyank_event
  after_commit :remove_from_storage, on: :create
  after_commit :remove_version_contents, on: :create
  after_commit :expire_cache
  after_commit :update_search_index
  after_commit :send_gem_yanked_mail, on: :create

  attr_accessor :force

  def restore!
    restore_to_index
    restore_to_storage
    restore_version_contents
    destroy!
  end

  def ineligible?
    ineligible_reason.present?
  end

  def ineligible_reason
    if version.created_at&.before? MAXIMUM_VERSION_AGE.ago
      "Versions published more than 30 days ago cannot be deleted."
    elsif version.downloads_count > MAXIMUM_DOWNLOADS
      "Versions with more than 100,000 downloads cannot be deleted."
    end
  end

  def record_yank_forbidden_event!
    return unless user && version&.indexed? && ineligible?
    version.rubygem.record_event!(
      Events::RubygemEvent::VERSION_YANK_FORBIDDEN,
      reason: ineligible_reason,
      number: version.number,
      platform: version.platform,
      ruby_abi: version.ruby_abi,
      yanked_by: user.display_handle,
      actor_gid: user.to_gid,
      version_gid: version.to_gid
    )
  end

  private

  def serialize_version_writes
    version.rubygem.lock_version_writes!
    # A destroy or another yank may have committed while we waited. Validate
    # the current version before inserting the deletion, not the cached one.
    version.reload
    throw :abort unless valid?
  rescue ActiveRecord::RecordNotFound
    errors.add(:version, :blank)
    throw :abort
  end

  def version_is_indexed
    if version.staged?
      errors.add(:base, "#{rubygem_name} #{version} is staged and must be rejected instead of yanked")
    elsif !version.indexed?
      errors.add(:base, "#{rubygem_name} #{version} has already been deleted")
    end
  end

  def eligibility
    return if force
    errors.add(:base, ineligible_reason) if ineligible?
  end

  def metadata_matches_version
    errors.add(:rubygem, "does not match version rubygem name") unless rubygem == version.rubygem.name
    errors.add(:number, "does not match version number") unless number == version.number
    errors.add(:platform, "does not match version platform") unless platform == version.platform
    errors.add(:ruby_abi, "does not match version Ruby ABI") unless ruby_abi == version.ruby_abi
  end

  def rubygem_name
    version.rubygem.name
  end

  def record_metadata
    self.rubygem = rubygem_name
    self.number = version.number
    self.platform = version.platform
    self.ruby_abi = version.ruby_abi
  end

  def expire_cache
    purge_fastly
    GemCachePurger.call(rubygem)
  end

  def remove_from_index
    version.update!(indexed: false, yanked_at: Time.now.utc, status: Version::YANKED)
    reindex
    Rstuf::RemoveJob.perform_later(version:)
  end

  def restore_to_index
    version.update!(indexed: true, yanked_at: nil, yanked_info_checksum_v2: nil, status: Version::PUBLISHED, published_at: Time.now.utc)
    reindex
    Rstuf::AddJob.perform_later(version:)
  end

  def reindex
    Indexer.perform_later
    UploadInfoFileJob.perform_later(rubygem_name: rubygem_name)
    UploadVersionsFileJob.perform_later
    UploadNamesFileJob.perform_later
  end

  def remove_from_storage
    RubygemFs.instance.remove(version.gem_storage_key, version.spec_storage_key)
  end

  def restore_to_storage
    RubygemFs.instance.restore(version.gem_storage_key)
    RubygemFs.instance.restore(version.spec_storage_key)
  end

  def remove_version_contents
    YankVersionContentsJob.perform_later(version:)
  end

  def restore_version_contents
    StoreVersionContentsJob.perform_later(version:)
  end

  def purge_fastly
    FastlyPurgeJob.perform_later(path: version.gem_storage_key, soft: false)
    FastlyPurgeJob.perform_later(path: version.spec_storage_key, soft: false)
  end

  def update_search_index
    ReindexRubygemJob.perform_later(rubygem: version.rubygem)
  end

  def set_yanked_info_checksum
    gem_info = GemInfo.new(version.rubygem.name)

    version.yanked_info_checksum_v2 = gem_info.info_checksum
    version.save(validate: false)
  end

  def send_gem_yanked_mail
    rubygem = version.rubygem
    notify_yanked(rubygem.push_notifiable_owners)
    notify_yanked(rubygem.organization.push_notifiable_members) if rubygem.organization.present?
  end

  def notify_yanked(users)
    users.each do |notified_user|
      Mailer.gem_yanked(user.id, version.id, notified_user.id).deliver_later
    end
  end

  def record_yank_event
    version.rubygem.record_event!(Events::RubygemEvent::VERSION_YANKED, number: version.number, platform: version.platform,
      ruby_abi: version.ruby_abi, yanked_by: user&.display_handle, actor_gid: user&.to_gid, version_gid: version.to_gid, force:)
  end

  def record_unyank_event
    version.rubygem.record_event!(Events::RubygemEvent::VERSION_UNYANKED, number: version.number, platform: version.platform,
      ruby_abi: version.ruby_abi, version_gid: version.to_gid)
  end
end
