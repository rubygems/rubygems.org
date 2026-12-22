# frozen_string_literal: true

class GemDownload < ApplicationRecord
  belongs_to :rubygem, optional: true
  belongs_to :version, optional: true

  scope(:most_downloaded_gems, -> { for_versions.includes(:version).order(count: :desc) })
  scope(:for_versions, -> { where.not(version_id: 0) })
  scope(:for_rubygems, -> { where(version_id: 0) })
  scope(:total, -> { where(version_id: 0, rubygem_id: 0) })

  class << self
    def for_all_gems
      GemDownload.create_with(count: 0).find_or_create_by!(version_id: 0, rubygem_id: 0)
    end

    def count_for_version(id)
      v = Version.find(id)
      return 0 unless v

      count_for(rubygem_id: v.rubygem_id, version_id: v.id)
    end

    def count_for_rubygem(id)
      count_for(rubygem_id: id)
    end

    def total_count
      count_for
    end

    # version_id: 0 stores count for total gem downloads
    # we need to find the second maximum
    def most_downloaded_gem_count
      count_by_sql "SELECT MAX(count) FROM gem_downloads WHERE rubygem_id <> 0"
    end

    def increment(count, rubygem_id:, version_id: 0)
      scope = GemDownload.where(rubygem_id: rubygem_id).select("id")
      scope = scope.where(version_id: version_id)
      return scope.first if count.zero?

      # TODO: Remove this comments, once we move to GemDownload only.
      # insert = "INSERT INTO #{quoted_table_name} (rubygem_id, version_id, count) SELECT ?, ?, ?"
      # find_by_sql(["WITH upsert AS (#{update}) #{insert} WHERE NOT EXISTS (SELECT * FROM upsert)", count, rubygem_id, version_id, count]).first
      scope.update_all(["count = count + ?", count])
    end

    # Takes an array where members have the form
    #   [full_name, count]
    # E.g.:
    #   ['rake-10.4.2', 1]
    def bulk_update(ary)
      updates = prepare_bulk_update(ary)
      return if updates.nil?

      updated_gem_downloads = apply_bulk_update(updates)
      sync_search_index(updated_gem_downloads)
    end

    def prepare_bulk_update(ary)
      counts_by_full_name = Hash.new(0)
      ary.each { |full_name, count| counts_by_full_name[full_name] += count }
      return if counts_by_full_name.empty?

      versions = Version.where(full_name: counts_by_full_name.keys)
        .pluck(:full_name, :rubygem_id, :id)
        .to_h { |full_name, rubygem_id, id| [full_name, [rubygem_id, id]] }
      return if versions.empty?

      updates_by_version = []
      updates_by_gem = Hash.new(0)
      total_count = 0

      versions.each do |full_name, (rubygem_id, version_id)|
        version_count = counts_by_full_name[full_name]
        updates_by_version << [rubygem_id, version_id, version_count]
        updates_by_gem[rubygem_id] += version_count
        total_count += version_count
      end

      {
        updates_by_version: updates_by_version,
        updates_by_gem: updates_by_gem,
        total_count: total_count
      }
    end

    def apply_bulk_update(updates)
      updates[:updates_by_version].each_slice(1_000) do |slice|
        rubygem_ids = []
        version_ids = []
        downloads = []
        slice.each do |rubygem_id, version_id, version_count|
          rubygem_ids << rubygem_id
          version_ids << version_id
          downloads << version_count
        end
        increment_versions(rubygem_ids, version_ids, downloads)
      end

      updated_gem_downloads = increment_rubygems(updates[:updates_by_gem].keys, updates[:updates_by_gem].values)
      increment(updates[:total_count], rubygem_id: 0, version_id: 0)
      updated_gem_downloads
    end

    def sync_search_index(updated_gem_downloads)
      return if updated_gem_downloads.empty?

      updates_by_version = most_recent_version_downloads(updated_gem_downloads.keys)
      bulk_update_query = updated_gem_downloads.map do |id, downloads|
        update_query(id, downloads, updates_by_version[id])
      end

      Searchkick.client.bulk body: bulk_update_query
    rescue Faraday::ConnectionFailed, Searchkick::Error, OpenSearch::Transport::Transport::Error => e
      logger.debug { { message: "ES update failed", exception: e, updated_gem_downloads: } }
    end

    private

    def count_for(rubygem_id: 0, version_id: 0)
      count = GemDownload.where(rubygem_id: rubygem_id, version_id: version_id).pick(:count)
      count || 0
    end

    def increment_versions(rubygem_ids, version_ids, downloads)
      query = <<~SQL.squish
        count = #{quoted_table_name}.count + updates_by_gem.downloads
        FROM
          (SELECT UNNEST(ARRAY[?]) AS r_id, UNNEST(ARRAY[?]) AS v_id, UNNEST(ARRAY[?]) AS downloads) AS updates_by_gem
        WHERE #{quoted_table_name}.rubygem_id = updates_by_gem.r_id AND #{quoted_table_name}.version_id = updates_by_gem.v_id
      SQL
      update_all([query, rubygem_ids, version_ids, downloads])
    end

    def increment_rubygems(rubygem_ids, downloads)
      sql = sanitize_sql_array([<<~SQL.squish, rubygem_ids, downloads])
        UPDATE #{quoted_table_name}
        SET count = #{quoted_table_name}.count + updates_by_gem.downloads
        FROM
          (SELECT UNNEST(ARRAY[?]) AS r_id, UNNEST(ARRAY[?]) AS downloads) AS updates_by_gem
        WHERE #{quoted_table_name}.rubygem_id = updates_by_gem.r_id AND #{quoted_table_name}.version_id = 0
        RETURNING #{quoted_table_name}.rubygem_id, #{quoted_table_name}.count
      SQL
      connection.exec_query(sql, "GemDownload Update").rows.to_h
    end

    def update_query(id, downloads, version_downloads)
      { update: { _index: Rubygem.searchkick_index.name,
                  _id: id,
                  data: { doc: { downloads: downloads, version_downloads: version_downloads } } } }
    end

    def most_recent_version_downloads(rubygem_ids)
      latest_by_gem = Version.latest.where(rubygem_id: rubygem_ids).order(:rubygem_id).most_recent_first
        .pluck(Arel.sql("DISTINCT ON (versions.rubygem_id) versions.rubygem_id, versions.id")).to_h

      missing_ids = rubygem_ids - latest_by_gem.keys
      if missing_ids.any?
        fallback_by_gem = Version.where(rubygem_id: missing_ids)
          .order(Arel.sql("versions.rubygem_id ASC, CASE WHEN versions.indexed THEN 0 ELSE 1 END, versions.position ASC, versions.id DESC"))
          .pluck(Arel.sql("DISTINCT ON (versions.rubygem_id) versions.rubygem_id, versions.id")).to_h
        latest_by_gem.merge!(fallback_by_gem)
      end

      updates_by_version = where(version_id: latest_by_gem.values).pluck(:rubygem_id, :count).to_h
      rubygem_ids.each { |id| updates_by_version[id] ||= 0 }
      updates_by_version
    end
  end
end
