# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_22_123026) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "hstore"
  enable_extension "pg_catalog.plpgsql"
  enable_extension "pg_trgm"
  enable_extension "pgcrypto"

  create_table "admin_github_users", force: :cascade do |t|
    t.string "avatar_url"
    t.datetime "created_at", null: false
    t.string "github_id"
    t.json "info_data"
    t.boolean "is_admin"
    t.string "login"
    t.string "oauth_token"
    t.datetime "updated_at", null: false
    t.index ["github_id"], name: "index_admin_github_users_on_github_id", unique: true
  end

  create_table "advisories", force: :cascade do |t|
    t.string "aliases", default: [], null: false, array: true
    t.datetime "created_at", null: false
    t.string "identifier", null: false
    t.datetime "modified_at", null: false
    t.datetime "published_at"
    t.jsonb "ranges", default: [], null: false
    t.string "rubygem_name", null: false
    t.string "severity"
    t.text "summary", null: false
    t.string "type", null: false
    t.datetime "updated_at", null: false
    t.string "url", null: false
    t.datetime "withdrawn_at"
    t.index ["rubygem_name"], name: "index_advisories_on_rubygem_name"
    t.index ["type", "identifier", "rubygem_name"], name: "index_advisories_on_type_and_identifier_and_rubygem_name", unique: true
  end

  create_table "api_key_rubygem_scopes", force: :cascade do |t|
    t.bigint "api_key_id", null: false
    t.datetime "created_at", null: false
    t.bigint "ownership_id", null: false
    t.datetime "updated_at", null: false
    t.index ["api_key_id"], name: "index_api_key_rubygem_scopes_on_api_key_id"
  end

  create_table "api_keys", force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.datetime "expires_at", precision: nil
    t.string "hashed_key", null: false
    t.datetime "last_accessed_at", precision: nil
    t.boolean "mfa", default: false, null: false
    t.string "name", null: false
    t.bigint "owner_id"
    t.string "owner_type"
    t.string "scopes", array: true
    t.datetime "soft_deleted_at"
    t.string "soft_deleted_rubygem_name"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["hashed_key"], name: "index_api_keys_on_hashed_key", unique: true
    t.index ["name"], name: "index_api_keys_on_name_trigram_for_users", opclass: :gin_trgm_ops, where: "((owner_type)::text = 'User'::text)", using: :gin
    t.index ["owner_type", "owner_id"], name: "index_api_keys_on_owner"
    t.check_constraint "owner_id IS NOT NULL", name: "api_keys_owner_id_null"
    t.check_constraint "owner_type IS NOT NULL", name: "api_keys_owner_type_null"
    t.check_constraint "scopes IS NOT NULL", name: "api_keys_scopes_null"
  end

  create_table "attestations", force: :cascade do |t|
    t.jsonb "body"
    t.datetime "created_at", null: false
    t.string "media_type"
    t.datetime "updated_at", null: false
    t.bigint "version_id", null: false
    t.index ["version_id"], name: "index_attestations_on_version_id"
  end

  create_table "audits", force: :cascade do |t|
    t.string "action", null: false
    t.bigint "admin_github_user_id", null: false
    t.bigint "auditable_id", null: false
    t.string "auditable_type", null: false
    t.text "audited_changes"
    t.string "comment"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["admin_github_user_id"], name: "index_audits_on_admin_github_user_id"
    t.index ["auditable_type", "auditable_id"], name: "index_audits_on_auditable"
  end

  create_table "blazer_audits", force: :cascade do |t|
    t.datetime "created_at"
    t.string "data_source"
    t.bigint "query_id"
    t.text "statement"
    t.bigint "user_id"
    t.index ["query_id"], name: "index_blazer_audits_on_query_id"
    t.index ["user_id"], name: "index_blazer_audits_on_user_id"
  end

  create_table "blazer_checks", force: :cascade do |t|
    t.string "check_type"
    t.datetime "created_at", null: false
    t.bigint "creator_id"
    t.text "emails"
    t.datetime "last_run_at"
    t.text "message"
    t.bigint "query_id"
    t.string "schedule"
    t.text "slack_channels"
    t.string "state"
    t.datetime "updated_at", null: false
    t.index ["creator_id"], name: "index_blazer_checks_on_creator_id"
    t.index ["query_id"], name: "index_blazer_checks_on_query_id"
  end

  create_table "blazer_dashboard_queries", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "dashboard_id"
    t.integer "position"
    t.bigint "query_id"
    t.datetime "updated_at", null: false
    t.index ["dashboard_id"], name: "index_blazer_dashboard_queries_on_dashboard_id"
    t.index ["query_id"], name: "index_blazer_dashboard_queries_on_query_id"
  end

  create_table "blazer_dashboards", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "creator_id"
    t.string "name"
    t.datetime "updated_at", null: false
    t.index ["creator_id"], name: "index_blazer_dashboards_on_creator_id"
  end

  create_table "blazer_queries", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "creator_id"
    t.string "data_source"
    t.text "description"
    t.string "name"
    t.text "statement"
    t.string "status"
    t.datetime "updated_at", null: false
    t.index ["creator_id"], name: "index_blazer_queries_on_creator_id"
  end

  create_table "blocked_email_domains", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "domain", null: false
    t.text "notes"
    t.integer "source", default: 0, null: false
    t.datetime "updated_at", null: false
    t.index ["domain"], name: "index_blocked_email_domains_on_domain", unique: true
    t.index ["source"], name: "index_blocked_email_domains_on_source"
  end

  create_table "deletions", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.string "number"
    t.string "platform"
    t.string "ruby_abi"
    t.string "rubygem"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.bigint "version_id"
    t.index ["user_id"], name: "index_deletions_on_user_id"
    t.index ["version_id"], name: "index_deletions_on_version_id"
  end

  create_table "dependencies", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.string "requirements"
    t.integer "rubygem_id"
    t.string "scope"
    t.string "unresolved_name"
    t.datetime "updated_at", precision: nil
    t.integer "version_id"
    t.index ["rubygem_id", "version_id"], name: "index_dependencies_on_rubygem_id_and_version_id", include: ["scope"]
    t.index ["unresolved_name", "id"], name: "index_dependencies_on_unresolved_name_and_id_nonnull", where: "(unresolved_name IS NOT NULL)"
    t.index ["version_id"], name: "index_dependencies_on_version_id"
  end

  create_table "email_domain_allowlists", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "domain", null: false
    t.text "notes"
    t.datetime "updated_at", null: false
    t.index ["domain"], name: "index_email_domain_allowlists_on_domain", unique: true
  end

  create_table "events_organization_events", force: :cascade do |t|
    t.jsonb "additional"
    t.datetime "created_at", null: false
    t.bigint "geoip_info_id"
    t.bigint "ip_address_id"
    t.bigint "organization_id", null: false
    t.string "tag", null: false
    t.string "trace_id"
    t.datetime "updated_at", null: false
    t.index ["geoip_info_id"], name: "index_events_organization_events_on_geoip_info_id"
    t.index ["ip_address_id"], name: "index_events_organization_events_on_ip_address_id"
    t.index ["organization_id"], name: "index_events_organization_events_on_organization_id"
    t.index ["tag"], name: "index_events_organization_events_on_tag"
  end

  create_table "events_rubygem_events", force: :cascade do |t|
    t.jsonb "additional"
    t.datetime "created_at", null: false
    t.bigint "geoip_info_id"
    t.bigint "ip_address_id"
    t.bigint "rubygem_id", null: false
    t.string "tag", null: false
    t.string "trace_id"
    t.datetime "updated_at", null: false
    t.index ["geoip_info_id"], name: "index_events_rubygem_events_on_geoip_info_id"
    t.index ["ip_address_id"], name: "index_events_rubygem_events_on_ip_address_id"
    t.index ["rubygem_id"], name: "index_events_rubygem_events_on_rubygem_id"
    t.index ["tag"], name: "index_events_rubygem_events_on_tag"
  end

  create_table "events_user_events", force: :cascade do |t|
    t.jsonb "additional"
    t.datetime "created_at", null: false
    t.bigint "geoip_info_id"
    t.bigint "ip_address_id"
    t.string "tag", null: false
    t.string "trace_id"
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["geoip_info_id"], name: "index_events_user_events_on_geoip_info_id"
    t.index ["ip_address_id"], name: "index_events_user_events_on_ip_address_id"
    t.index ["tag"], name: "index_events_user_events_on_tag"
    t.index ["user_id"], name: "index_events_user_events_on_user_id"
  end

  create_table "flipper_features", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "key", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_flipper_features_on_key", unique: true
  end

  create_table "flipper_gates", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "feature_key", null: false
    t.string "key", null: false
    t.datetime "updated_at", null: false
    t.text "value"
    t.index ["feature_key", "key", "value"], name: "index_flipper_gates_on_feature_key_and_key_and_value", unique: true
  end

  create_table "gem_downloads", id: :serial, force: :cascade do |t|
    t.bigint "count"
    t.integer "rubygem_id", null: false
    t.integer "version_id", null: false
    t.index ["count"], name: "index_gem_downloads_on_count", order: :desc
    t.index ["rubygem_id", "version_id"], name: "index_gem_downloads_on_rubygem_id_and_version_id", unique: true
    t.index ["version_id", "rubygem_id", "count"], name: "index_gem_downloads_on_version_id_and_rubygem_id_and_count"
  end

  create_table "gem_name_reservations", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.bigint "organization_id"
    t.datetime "updated_at", null: false
    t.index ["name"], name: "index_gem_name_reservations_on_name", unique: true
    t.index ["organization_id"], name: "index_gem_name_reservations_on_organization_id"
  end

  create_table "gem_typo_exceptions", force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.text "info"
    t.string "name"
    t.datetime "updated_at", precision: nil, null: false
  end

  create_table "geoip_infos", force: :cascade do |t|
    t.string "city"
    t.string "continent_code", limit: 2
    t.string "country_code", limit: 2
    t.string "country_code3", limit: 3
    t.string "country_name"
    t.datetime "created_at", null: false
    t.string "region"
    t.datetime "updated_at", null: false
    t.index ["continent_code", "country_code", "country_code3", "country_name", "region", "city"], name: "index_geoip_infos_on_fields", unique: true
  end

  create_table "good_job_batches", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.integer "callback_priority"
    t.text "callback_queue_name"
    t.datetime "created_at", null: false
    t.text "description"
    t.datetime "discarded_at"
    t.datetime "enqueued_at"
    t.datetime "finished_at"
    t.text "on_discard"
    t.text "on_finish"
    t.text "on_success"
    t.jsonb "serialized_properties"
    t.datetime "updated_at", null: false
  end

  create_table "good_job_executions", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "active_job_id", null: false
    t.datetime "created_at", null: false
    t.interval "duration"
    t.text "error"
    t.text "error_backtrace", array: true
    t.integer "error_event", limit: 2
    t.datetime "finished_at"
    t.text "job_class"
    t.uuid "process_id"
    t.text "queue_name"
    t.datetime "scheduled_at"
    t.jsonb "serialized_params"
    t.datetime "updated_at", null: false
    t.index ["active_job_id", "created_at"], name: "index_good_job_executions_on_active_job_id_and_created_at"
    t.index ["process_id", "created_at"], name: "index_good_job_executions_on_process_id_and_created_at"
  end

  create_table "good_job_processes", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "lock_type", limit: 2
    t.jsonb "state"
    t.datetime "updated_at", null: false
  end

  create_table "good_job_settings", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "key"
    t.datetime "updated_at", null: false
    t.jsonb "value"
    t.index ["key"], name: "index_good_job_settings_on_key", unique: true
  end

  create_table "good_jobs", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "active_job_id"
    t.uuid "batch_callback_id"
    t.uuid "batch_id"
    t.text "concurrency_key"
    t.datetime "created_at", null: false
    t.datetime "cron_at"
    t.text "cron_key"
    t.text "error"
    t.integer "error_event", limit: 2
    t.integer "executions_count"
    t.datetime "finished_at"
    t.boolean "is_discrete"
    t.text "job_class"
    t.text "labels", array: true
    t.datetime "locked_at"
    t.uuid "locked_by_id"
    t.datetime "performed_at"
    t.integer "priority"
    t.text "queue_name"
    t.uuid "retried_good_job_id"
    t.datetime "scheduled_at"
    t.jsonb "serialized_params"
    t.datetime "updated_at", null: false
    t.index ["active_job_id", "created_at"], name: "index_good_jobs_on_active_job_id_and_created_at"
    t.index ["batch_callback_id"], name: "index_good_jobs_on_batch_callback_id", where: "(batch_callback_id IS NOT NULL)"
    t.index ["batch_id"], name: "index_good_jobs_on_batch_id", where: "(batch_id IS NOT NULL)"
    t.index ["concurrency_key"], name: "index_good_jobs_on_concurrency_key_when_unfinished", where: "(finished_at IS NULL)"
    t.index ["cron_key", "created_at"], name: "index_good_jobs_on_cron_key_and_created_at_cond", where: "(cron_key IS NOT NULL)"
    t.index ["cron_key", "cron_at"], name: "index_good_jobs_on_cron_key_and_cron_at_cond", unique: true, where: "(cron_key IS NOT NULL)"
    t.index ["finished_at"], name: "index_good_jobs_jobs_on_finished_at", where: "((retried_good_job_id IS NULL) AND (finished_at IS NOT NULL))"
    t.index ["labels"], name: "index_good_jobs_on_labels", where: "(labels IS NOT NULL)", using: :gin
    t.index ["locked_by_id"], name: "index_good_jobs_on_locked_by_id", where: "(locked_by_id IS NOT NULL)"
    t.index ["priority", "created_at"], name: "index_good_job_jobs_for_candidate_lookup", where: "(finished_at IS NULL)"
    t.index ["priority", "created_at"], name: "index_good_jobs_jobs_on_priority_created_at_when_unfinished", order: { priority: "DESC NULLS LAST" }, where: "(finished_at IS NULL)"
    t.index ["priority", "scheduled_at"], name: "index_good_jobs_on_priority_scheduled_at_unfinished_unlocked", where: "((finished_at IS NULL) AND (locked_by_id IS NULL))"
    t.index ["queue_name", "priority", "created_at"], name: "index_good_jobs_on_queue_dequeue_ordered", where: "(finished_at IS NULL)"
    t.index ["queue_name", "priority", "job_class"], name: "index_good_jobs_on_queue_priority_job_class_when_discarded", where: "((retried_good_job_id IS NULL) AND (finished_at IS NOT NULL) AND (error IS NOT NULL))"
    t.index ["queue_name", "scheduled_at"], name: "index_good_jobs_on_queue_name_and_scheduled_at", where: "(finished_at IS NULL)"
    t.index ["scheduled_at"], name: "index_good_jobs_on_scheduled_at", where: "(finished_at IS NULL)"
  end

  create_table "ip_addresses", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "geoip_info_id"
    t.text "hashed_ip_address", null: false
    t.inet "ip_address", null: false
    t.datetime "updated_at", null: false
    t.index ["geoip_info_id"], name: "index_ip_addresses_on_geoip_info_id"
    t.index ["hashed_ip_address"], name: "index_ip_addresses_on_hashed_ip_address", unique: true
    t.index ["ip_address"], name: "index_ip_addresses_on_ip_address", unique: true
  end

  create_table "link_verifications", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "failures_since_last_verification", default: 0
    t.datetime "last_failure_at"
    t.datetime "last_verified_at"
    t.bigint "linkable_id", null: false
    t.string "linkable_type", null: false
    t.datetime "updated_at", null: false
    t.string "uri", null: false
    t.index ["linkable_id", "linkable_type", "uri"], name: "index_link_verifications_on_linkable_and_uri"
    t.index ["linkable_type", "linkable_id"], name: "index_link_verifications_on_linkable"
  end

  create_table "linksets", id: :serial, force: :cascade do |t|
    t.string "bugs"
    t.string "code"
    t.datetime "created_at", precision: nil
    t.string "docs"
    t.string "home"
    t.string "mail"
    t.integer "rubygem_id"
    t.datetime "updated_at", precision: nil
    t.string "wiki"
    t.index ["rubygem_id"], name: "index_linksets_on_rubygem_id"
  end

  create_table "log_tickets", id: :serial, force: :cascade do |t|
    t.integer "backend", default: 0
    t.datetime "created_at", precision: nil, null: false
    t.string "directory"
    t.string "key"
    t.integer "processed_count"
    t.string "status"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["directory", "key"], name: "index_log_tickets_on_directory_and_key", unique: true
    t.index ["id"], name: "index_log_tickets_on_id_where_pending", where: "((status)::text = 'pending'::text)"
  end

  create_table "maintenance_tasks_runs", force: :cascade do |t|
    t.text "arguments"
    t.text "backtrace"
    t.datetime "created_at", null: false
    t.string "cursor"
    t.datetime "ended_at", precision: nil
    t.string "error_class"
    t.string "error_message"
    t.string "job_id"
    t.integer "lock_version", default: 0, null: false
    t.text "metadata"
    t.datetime "started_at", precision: nil
    t.string "status", default: "enqueued", null: false
    t.string "task_name", null: false
    t.bigint "tick_count", default: 0, null: false
    t.bigint "tick_total"
    t.float "time_running", default: 0.0, null: false
    t.datetime "updated_at", null: false
    t.index ["task_name", "status", "created_at"], name: "index_maintenance_tasks_runs", order: { created_at: :desc }
  end

  create_table "memberships", force: :cascade do |t|
    t.datetime "confirmed_at", precision: nil
    t.datetime "created_at", null: false
    t.datetime "invitation_expires_at"
    t.bigint "invited_by_id"
    t.bigint "organization_id", null: false
    t.boolean "push_notifier", default: true, null: false
    t.integer "role", default: 50, null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["invited_by_id"], name: "index_memberships_on_invited_by_id"
    t.index ["organization_id"], name: "index_memberships_on_organization_id"
    t.index ["user_id", "organization_id"], name: "index_memberships_on_user_id_and_organization_id", unique: true
    t.index ["user_id"], name: "index_memberships_on_user_id"
  end

  create_table "oidc_api_key_roles", force: :cascade do |t|
    t.jsonb "access_policy", null: false
    t.jsonb "api_key_permissions", null: false
    t.datetime "created_at", null: false
    t.datetime "deleted_at"
    t.string "name", null: false
    t.bigint "oidc_provider_id", null: false
    t.string "token", limit: 32, null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["oidc_provider_id"], name: "index_oidc_api_key_roles_on_oidc_provider_id"
    t.index ["token"], name: "index_oidc_api_key_roles_on_token", unique: true
    t.index ["user_id"], name: "index_oidc_api_key_roles_on_user_id"
  end

  create_table "oidc_id_tokens", force: :cascade do |t|
    t.bigint "api_key_id"
    t.datetime "created_at", null: false
    t.jsonb "jwt", null: false
    t.bigint "oidc_api_key_role_id", null: false
    t.datetime "updated_at", null: false
    t.index "(((jwt -> 'claims'::text) ->> 'iss'::text)), (((jwt -> 'claims'::text) ->> 'jti'::text))", name: "index_oidc_id_tokens_on_issuer_and_jti", unique: true
    t.index ["api_key_id"], name: "index_oidc_id_tokens_on_api_key_id"
    t.index ["oidc_api_key_role_id"], name: "index_oidc_id_tokens_on_oidc_api_key_role_id"
  end

  create_table "oidc_pending_trusted_publishers", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "expires_at", precision: nil, null: false
    t.string "rubygem_name"
    t.bigint "trusted_publisher_id", null: false
    t.string "trusted_publisher_type", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["trusted_publisher_type", "trusted_publisher_id"], name: "index_oidc_pending_trusted_publishers_on_trusted_publisher"
    t.index ["user_id"], name: "index_oidc_pending_trusted_publishers_on_user_id"
  end

  create_table "oidc_providers", force: :cascade do |t|
    t.jsonb "configuration"
    t.datetime "configuration_updated_at", precision: nil
    t.datetime "created_at", null: false
    t.text "issuer"
    t.jsonb "jwks"
    t.datetime "updated_at", null: false
    t.index ["issuer"], name: "index_oidc_providers_on_issuer", unique: true
  end

  create_table "oidc_rubygem_trusted_publishers", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "rubygem_id", null: false
    t.bigint "trusted_publisher_id", null: false
    t.string "trusted_publisher_type", null: false
    t.datetime "updated_at", null: false
    t.index ["rubygem_id", "trusted_publisher_id", "trusted_publisher_type"], name: "index_oidc_rubygem_trusted_publishers_unique", unique: true
    t.index ["trusted_publisher_type", "trusted_publisher_id"], name: "index_oidc_rubygem_trusted_publishers_on_trusted_publisher"
  end

  create_table "oidc_token_exchanges", force: :cascade do |t|
    t.bigint "oidc_provider_id", null: false
    t.string "jti", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["oidc_provider_id", "jti"], name: "index_oidc_token_exchanges_on_oidc_provider_id_and_jti", unique: true
  end

  create_table "oidc_trusted_publisher_github_actions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "environment"
    t.string "repository_name", null: false
    t.string "repository_owner", null: false
    t.string "repository_owner_id", null: false
    t.datetime "updated_at", null: false
    t.string "workflow_filename", null: false
    t.string "workflow_repository_name"
    t.string "workflow_repository_owner"
    t.index ["repository_owner", "repository_name", "repository_owner_id", "workflow_filename", "environment", "workflow_repository_owner", "workflow_repository_name"], name: "index_oidc_trusted_publisher_github_actions_claims", unique: true
  end

  create_table "oidc_trusted_publisher_id_tokens", force: :cascade do |t|
    t.bigint "api_key_id"
    t.bigint "asserted_owner_id"
    t.datetime "created_at", null: false
    t.string "jti", null: false
    t.bigint "oidc_provider_id", null: false
    t.datetime "updated_at", null: false
    t.index ["api_key_id"], name: "index_oidc_trusted_publisher_id_tokens_on_api_key_id"
    t.index ["asserted_owner_id"], name: "index_oidc_trusted_publisher_id_tokens_on_asserted_owner_id"
    t.index ["oidc_provider_id", "jti"], name: "index_oidc_trusted_publisher_id_tokens_on_provider_and_jti", unique: true
    t.index ["oidc_provider_id"], name: "index_oidc_trusted_publisher_id_tokens_on_oidc_provider_id"
  end

  create_table "organization_domain_checks", force: :cascade do |t|
    t.bigint "organization_domain_id", null: false
    t.datetime "checked_at", null: false
    t.string "result", null: false
    t.string "outcome", null: false
    t.text "message"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_domain_id", "checked_at", "id"], name: "index_organization_domain_checks_on_domain_latest", order: { checked_at: :desc, id: :desc }
  end

  create_table "organization_domains", force: :cascade do |t|
    t.bigint "organization_id", null: false
    t.string "domain", null: false
    t.string "token", null: false
    t.datetime "verified_at"
    t.datetime "last_checked_at"
    t.string "last_check_result"
    t.datetime "check_queued_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["domain"], name: "index_organization_domains_on_domain_verified", unique: true, where: "(verified_at IS NOT NULL)"
    t.index ["organization_id", "domain"], name: "index_organization_domains_on_organization_id_and_domain", unique: true
    t.index ["organization_id"], name: "index_organization_domains_on_organization_id"
    t.index ["token"], name: "index_organization_domains_on_token", unique: true
    t.check_constraint "domain::text = lower(domain::text)", name: "organization_domains_domain_lowercase"
  end

  create_table "organization_invites", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "invitable_id", null: false
    t.string "invitable_type", null: false
    t.string "role"
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["invitable_type", "invitable_id"], name: "index_organization_invites_on_invitable"
    t.index ["user_id"], name: "index_organization_invites_on_user_id"
  end

  create_table "organization_onboarding_invites", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "organization_onboarding_id", null: false
    t.string "role"
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["organization_onboarding_id"], name: "idx_on_organization_onboarding_id_e5b08868fb"
    t.index ["user_id"], name: "index_organization_onboarding_invites_on_user_id"
  end

  create_table "organization_onboardings", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "created_by_id", null: false
    t.text "error"
    t.datetime "onboarded_at"
    t.integer "onboarded_organization_id"
    t.string "organization_handle", null: false
    t.string "organization_name", null: false
    t.integer "rubygems", default: [], array: true
    t.string "status", null: false
    t.datetime "updated_at", null: false
  end

  create_table "organization_teams", force: :cascade do |t|
    t.string "handle", null: false
    t.string "name", null: false
    t.bigint "organization_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "organization_id, lower((handle)::text)", name: "index_organization_team_handle_on_organizations", unique: true
  end

  create_table "organizations", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "deleted_at", precision: nil
    t.string "handle", limit: 40
    t.string "name", limit: 255
    t.datetime "updated_at", null: false
    t.index "lower((handle)::text)", name: "index_organizations_on_lower_handle", unique: true
  end

  create_table "ownership_calls", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "note"
    t.bigint "rubygem_id"
    t.boolean "status", default: true, null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["rubygem_id"], name: "index_ownership_calls_on_rubygem_id"
    t.index ["user_id"], name: "index_ownership_calls_on_user_id"
  end

  create_table "ownership_requests", force: :cascade do |t|
    t.integer "approver_id"
    t.datetime "created_at", null: false
    t.text "note"
    t.bigint "ownership_call_id"
    t.bigint "rubygem_id"
    t.integer "status", limit: 2, default: 0, null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["ownership_call_id"], name: "index_ownership_requests_on_ownership_call_id"
    t.index ["rubygem_id"], name: "index_ownership_requests_on_rubygem_id"
    t.index ["user_id"], name: "index_ownership_requests_on_user_id"
  end

  create_table "ownerships", id: :serial, force: :cascade do |t|
    t.integer "authorizer_id"
    t.datetime "confirmed_at", precision: nil
    t.datetime "created_at", precision: nil
    t.boolean "owner_notifier", default: true, null: false
    t.boolean "ownership_request_notifier", default: true, null: false
    t.boolean "push_notifier", default: true, null: false
    t.integer "role", default: 70, null: false
    t.integer "rubygem_id"
    t.string "token"
    t.datetime "token_expires_at", precision: nil
    t.datetime "updated_at", precision: nil
    t.integer "user_id"
    t.index ["rubygem_id"], name: "index_ownerships_on_rubygem_id"
    t.index ["user_id", "rubygem_id"], name: "index_ownerships_on_user_id_and_rubygem_id", unique: true
  end

  create_table "prefix_reservations", force: :cascade do |t|
    t.string "prefix", null: false
    t.bigint "organization_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["organization_id"], name: "index_prefix_reservations_on_organization_id"
    t.index ["prefix"], name: "index_prefix_reservations_on_prefix", unique: true
  end

  create_table "rubygem_transfers", force: :cascade do |t|
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.bigint "created_by_id", null: false
    t.text "error"
    t.bigint "organization_id"
    t.integer "rubygems", default: [], array: true
    t.string "status", default: "pending", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_id"], name: "index_rubygem_transfers_on_created_by_id"
    t.index ["organization_id"], name: "index_rubygem_transfers_on_organization_id"
  end

  create_table "rubygems", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.boolean "indexed", default: false, null: false
    t.string "name"
    t.bigint "organization_id"
    t.datetime "updated_at", precision: nil
    t.integer "versions_count", default: 0, null: false
    t.index "lower((name)::text)", name: "index_rubygems_on_lower_name"
    t.index "regexp_replace(upper((name)::text), '[_-]'::text, ''::text, 'g'::text)", name: "dashunderscore_typos_idx"
    t.index "upper((name)::text) varchar_pattern_ops", name: "index_rubygems_upcase"
    t.index "upper(\"left\"((name)::text, 1)), name", name: "index_rubygems_on_letter_and_name_where_indexed", where: "(indexed = true)"
    t.index ["created_at"], name: "index_rubygems_on_created_at_where_indexed", order: :desc, where: "(indexed = true)"
    t.index ["indexed"], name: "index_rubygems_on_indexed"
    t.index ["name"], name: "index_rubygems_on_name", unique: true
    t.index ["organization_id"], name: "index_rubygems_on_organization_id"
  end

  create_table "sendgrid_events", force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.string "email"
    t.string "event_type"
    t.datetime "occurred_at", precision: nil
    t.jsonb "payload", null: false
    t.string "sendgrid_id", null: false
    t.string "status", null: false
    t.datetime "updated_at", precision: nil, null: false
    t.index ["email", "event_type", "occurred_at"], name: "index_sendgrid_events_on_email_and_event_type_and_occurred_at"
    t.index ["email"], name: "index_sendgrid_events_on_email"
    t.index ["sendgrid_id"], name: "index_sendgrid_events_on_sendgrid_id", unique: true
  end

  create_table "subscriptions", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.integer "rubygem_id"
    t.datetime "updated_at", precision: nil
    t.integer "user_id"
    t.index ["rubygem_id"], name: "index_subscriptions_on_rubygem_id"
    t.index ["user_id"], name: "index_subscriptions_on_user_id"
  end

  create_table "users", id: :serial, force: :cascade do |t|
    t.string "api_key"
    t.string "blocked_email"
    t.string "confirmation_token", limit: 128
    t.datetime "created_at", precision: nil
    t.datetime "deleted_at"
    t.string "email"
    t.string "email_confirmation_email"
    t.string "email_confirmation_token_digest"
    t.datetime "email_confirmation_token_expires_at"
    t.boolean "email_confirmed", default: false, null: false
    t.boolean "email_reset"
    t.string "encrypted_password", limit: 128
    t.string "full_name"
    t.string "handle"
    t.boolean "hide_email", default: true
    t.integer "mail_fails", default: 0
    t.string "mfa_hashed_recovery_codes", default: [], array: true
    t.integer "mfa_level", default: 0
    t.string "password_reset_token_digest"
    t.datetime "password_reset_token_expires_at"
    t.datetime "policies_acknowledged_at"
    t.boolean "public_email", default: false, null: false
    t.string "remember_token", limit: 128
    t.datetime "remember_token_expires_at", precision: nil
    t.string "salt", limit: 128
    t.string "token", limit: 128
    t.datetime "token_expires_at", precision: nil
    t.string "totp_seed"
    t.string "twitter_username"
    t.string "unconfirmed_email"
    t.datetime "updated_at", precision: nil
    t.string "webauthn_id"
    t.index "lower((email)::text) varchar_pattern_ops", name: "index_users_on_lower_email"
    t.index "lower((handle)::text)", name: "index_users_on_lower_handle"
    t.index ["blocked_email"], name: "index_users_on_blocked_email_trigram", opclass: :gin_trgm_ops, where: "(blocked_email IS NOT NULL)", using: :gin
    t.index ["email"], name: "index_users_on_email"
    t.index ["email"], name: "index_users_on_email_trigram", opclass: :gin_trgm_ops, using: :gin
    t.index ["email_confirmation_token_digest"], name: "index_users_on_email_confirmation_token_digest", unique: true
    t.index ["handle"], name: "index_users_on_handle"
    t.index ["handle"], name: "index_users_on_handle_trigram", opclass: :gin_trgm_ops, using: :gin
    t.index ["id", "confirmation_token"], name: "index_users_on_id_and_confirmation_token"
    t.index ["id", "token"], name: "index_users_on_id_and_token"
    t.index ["id"], name: "index_users_on_policies_not_acknowledged", where: "(policies_acknowledged_at IS NULL)"
    t.index ["password_reset_token_digest"], name: "index_users_on_password_reset_token_digest", unique: true
    t.index ["remember_token"], name: "index_users_on_remember_token"
    t.index ["token"], name: "index_users_on_token"
    t.index ["webauthn_id"], name: "index_users_on_webauthn_id", unique: true
  end

  create_table "versions", id: :serial, force: :cascade do |t|
    t.text "authors"
    t.datetime "built_at", precision: nil
    t.string "canonical_number"
    t.text "cert_chain"
    t.string "content_address"
    t.datetime "created_at", precision: nil
    t.text "description"
    t.string "full_name"
    t.string "gem_full_name"
    t.string "gem_platform"
    t.boolean "indexed", default: true
    t.string "info_checksum_v2"
    t.boolean "latest"
    t.string "licenses"
    t.hstore "metadata", default: {}, null: false
    t.string "number"
    t.string "platform"
    t.integer "position"
    t.boolean "prerelease"
    t.bigint "pusher_api_key_id"
    t.bigint "pusher_id"
    t.string "required_ruby_version"
    t.string "required_rubygems_version", limit: 255
    t.text "requirements"
    t.string "ruby_abi"
    t.integer "rubygem_id"
    t.string "sha256"
    t.integer "size"
    t.string "spec_sha256", limit: 44
    t.text "summary"
    t.datetime "updated_at", precision: nil
    t.datetime "yanked_at", precision: nil
    t.string "yanked_info_checksum_v2"
    t.index "lower((full_name)::text)", name: "index_versions_on_lower_full_name"
    t.index "lower((gem_full_name)::text)", name: "index_versions_on_lower_gem_full_name"
    t.index ["built_at"], name: "index_versions_on_built_at"
    t.index ["canonical_number", "rubygem_id", "platform", "ruby_abi"], name: "index_versions_canonical_platform_abi", unique: true, where: "(ruby_abi IS NOT NULL)"
    t.index ["canonical_number", "rubygem_id", "platform"], name: "index_versions_canonical_platform"
    t.index ["canonical_number", "rubygem_id", "platform"], name: "index_versions_canonical_platform_no_abi", unique: true, where: "(ruby_abi IS NULL)"
    t.index ["created_at"], name: "index_versions_on_created_at"
    t.index ["full_name"], name: "index_versions_on_full_name"
    t.index ["id"], name: "index_versions_on_id_for_indexed_position_zero", where: "(indexed AND (\"position\" = 0))", include: ["rubygem_id"]
    t.index ["indexed", "yanked_at"], name: "index_versions_on_indexed_and_yanked_at"
    t.index ["number"], name: "index_versions_on_number"
    t.index ["position", "rubygem_id"], name: "index_versions_on_position_and_rubygem_id"
    t.index ["prerelease"], name: "index_versions_on_prerelease"
    t.index ["pusher_api_key_id"], name: "index_versions_on_pusher_api_key_id"
    t.index ["pusher_id"], name: "index_versions_on_pusher_id"
    t.index ["rubygem_id", "created_at"], name: "index_versions_on_rubygem_id_and_created_at", order: { created_at: :desc }, where: "(indexed = true)"
    t.index ["rubygem_id", "number", "content_address"], name: "index_versions_number_content_address", unique: true, where: "(content_address IS NOT NULL)"
    t.index ["rubygem_id", "number", "platform", "ruby_abi"], name: "index_versions_number_platform_abi", unique: true, where: "(ruby_abi IS NOT NULL)"
    t.index ["rubygem_id", "number", "platform"], name: "index_versions_number_platform"
    t.index ["rubygem_id", "number", "platform"], name: "index_versions_number_platform_no_abi", unique: true, where: "(ruby_abi IS NULL)"
    t.index ["rubygem_id", "position", "created_at"], name: "index_versions_on_rubygem_id_and_position_and_created_at", order: { created_at: :desc }, where: "(indexed = true)", include: ["full_name", "number", "platform"]
    t.index ["rubygem_id", "position"], name: "index_versions_on_rubygem_id_and_position"
    t.index ["rubygem_id", "position"], name: "index_versions_on_rubygem_id_and_position_where_latest", where: "(latest = true)"
  end

  create_table "web_hooks", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil
    t.datetime "disabled_at", precision: nil
    t.text "disabled_reason"
    t.integer "failure_count", default: 0
    t.integer "failures_since_last_success", default: 0
    t.datetime "last_failure", precision: nil
    t.datetime "last_success", precision: nil
    t.integer "rubygem_id"
    t.integer "successes_since_last_failure", default: 0
    t.datetime "updated_at", precision: nil
    t.string "url"
    t.integer "user_id"
    t.index ["user_id", "rubygem_id"], name: "index_web_hooks_on_user_id_and_rubygem_id"
  end

  create_table "webauthn_credentials", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "external_id", null: false
    t.string "nickname", null: false
    t.string "public_key", null: false
    t.bigint "sign_count", default: 0, null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["external_id"], name: "index_webauthn_credentials_on_external_id", unique: true
    t.index ["user_id"], name: "index_webauthn_credentials_on_user_id"
  end

  create_table "webauthn_verifications", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "otp"
    t.datetime "otp_expires_at"
    t.string "path_token", limit: 128
    t.datetime "path_token_expires_at"
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["user_id"], name: "index_webauthn_verifications_on_user_id", unique: true
  end

  add_foreign_key "api_key_rubygem_scopes", "api_keys", name: "api_key_rubygem_scopes_api_key_id_fk"
  add_foreign_key "attestations", "versions"
  add_foreign_key "audits", "admin_github_users", name: "audits_admin_github_user_id_fk"
  add_foreign_key "events_organization_events", "geoip_infos"
  add_foreign_key "events_organization_events", "ip_addresses"
  add_foreign_key "events_organization_events", "organizations"
  add_foreign_key "events_rubygem_events", "geoip_infos"
  add_foreign_key "events_rubygem_events", "ip_addresses"
  add_foreign_key "events_rubygem_events", "rubygems"
  add_foreign_key "events_user_events", "geoip_infos"
  add_foreign_key "events_user_events", "ip_addresses"
  add_foreign_key "events_user_events", "users"
  add_foreign_key "ip_addresses", "geoip_infos"
  add_foreign_key "linksets", "rubygems", name: "linksets_rubygem_id_fk"
  add_foreign_key "memberships", "organizations"
  add_foreign_key "memberships", "users"
  add_foreign_key "oidc_api_key_roles", "oidc_providers"
  add_foreign_key "oidc_api_key_roles", "users"
  add_foreign_key "oidc_id_tokens", "api_keys"
  add_foreign_key "oidc_id_tokens", "oidc_api_key_roles"
  add_foreign_key "oidc_pending_trusted_publishers", "users"
  add_foreign_key "oidc_rubygem_trusted_publishers", "rubygems"
  add_foreign_key "oidc_token_exchanges", "oidc_providers"
  add_foreign_key "oidc_trusted_publisher_id_tokens", "api_keys", on_delete: :nullify
  add_foreign_key "oidc_trusted_publisher_id_tokens", "oidc_providers"
  add_foreign_key "oidc_trusted_publisher_id_tokens", "users", column: "asserted_owner_id"
  add_foreign_key "organization_domain_checks", "organization_domains"
  add_foreign_key "organization_domains", "organizations"
  add_foreign_key "organization_invites", "users"
  add_foreign_key "organization_onboarding_invites", "organization_onboardings"
  add_foreign_key "organization_onboarding_invites", "users"
  add_foreign_key "organization_teams", "organizations"
  add_foreign_key "ownership_calls", "rubygems", name: "ownership_calls_rubygem_id_fk"
  add_foreign_key "ownership_calls", "users", name: "ownership_calls_user_id_fk"
  add_foreign_key "ownership_requests", "ownership_calls", name: "ownership_requests_ownership_call_id_fk"
  add_foreign_key "ownership_requests", "rubygems", name: "ownership_requests_rubygem_id_fk"
  add_foreign_key "ownership_requests", "users", column: "approver_id", name: "ownership_requests_approver_id_fk"
  add_foreign_key "ownership_requests", "users", name: "ownership_requests_user_id_fk"
  add_foreign_key "ownerships", "users", on_delete: :cascade
  add_foreign_key "prefix_reservations", "organizations"
  add_foreign_key "rubygem_transfers", "organizations"
  add_foreign_key "rubygem_transfers", "users", column: "created_by_id"
  add_foreign_key "rubygems", "organizations", on_delete: :nullify
  add_foreign_key "versions", "api_keys", column: "pusher_api_key_id"
  add_foreign_key "versions", "rubygems", name: "versions_rubygem_id_fk"
  add_foreign_key "web_hooks", "users", name: "web_hooks_user_id_fk"
  add_foreign_key "webauthn_credentials", "users"
  add_foreign_key "webauthn_verifications", "users"
end
