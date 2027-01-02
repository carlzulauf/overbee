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

ActiveRecord::Schema[8.1].define(version: 2027_01_01_120000) do
  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "attachment_shares", force: :cascade do |t|
    t.integer "attachment_id", null: false
    t.string "slug", null: false
    t.boolean "public", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["attachment_id"], name: "index_attachment_shares_on_attachment_id", unique: true
    t.index ["slug"], name: "index_attachment_shares_on_slug", unique: true
  end

  create_table "catalog_endpoints", force: :cascade do |t|
    t.integer "model_server_id", null: false
    t.string "model_id", null: false
    t.string "provider_slug", null: false
    t.integer "context_length"
    t.float "input_price"
    t.float "output_price"
    t.string "quantization"
    t.boolean "supports_tools", default: false, null: false
    t.boolean "zero_retention", default: false, null: false
    t.index ["model_server_id", "model_id", "provider_slug"], name: "index_catalog_endpoints_uniquely", unique: true
  end

  create_table "catalog_models", force: :cascade do |t|
    t.integer "model_server_id", null: false
    t.string "model_id", null: false
    t.string "name"
    t.integer "context_length"
    t.float "input_price"
    t.float "output_price"
    t.boolean "supports_tools", default: false, null: false
    t.index ["model_server_id", "model_id"], name: "index_catalog_models_on_model_server_id_and_model_id", unique: true
  end

  create_table "catalog_providers", force: :cascade do |t|
    t.integer "model_server_id", null: false
    t.string "slug", null: false
    t.string "name", null: false
    t.string "headquarters"
    t.json "datacenters", default: [], null: false
    t.string "privacy_policy_url"
    t.index ["model_server_id", "slug"], name: "index_catalog_providers_on_model_server_id_and_slug", unique: true
  end

  create_table "chat_inputs", force: :cascade do |t|
    t.integer "user_id", null: false
    t.integer "project_id", null: false
    t.integer "chat_id"
    t.text "content", default: "", null: false
    t.string "client"
    t.bigint "version", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["chat_id"], name: "index_chat_inputs_on_chat_id"
    t.index ["project_id"], name: "index_chat_inputs_on_project_id"
    t.index ["user_id", "chat_id"], name: "index_chat_inputs_on_user_id_and_chat_id", unique: true, where: "chat_id IS NOT NULL"
    t.index ["user_id", "project_id"], name: "index_chat_inputs_on_new_chat", unique: true, where: "chat_id IS NULL"
  end

  create_table "chat_slug_aliases", force: :cascade do |t|
    t.integer "chat_id", null: false
    t.string "slug", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["chat_id"], name: "index_chat_slug_aliases_on_chat_id"
    t.index ["slug"], name: "index_chat_slug_aliases_on_slug", unique: true
  end

  create_table "chat_waits", force: :cascade do |t|
    t.integer "chat_id", null: false
    t.integer "tool_call_id"
    t.string "status", default: "waiting", null: false
    t.text "note", null: false
    t.datetime "wake_at", null: false
    t.text "condition"
    t.integer "check_every"
    t.datetime "next_check_at"
    t.integer "checks_count", default: 0, null: false
    t.integer "failed_checks", default: 0, null: false
    t.datetime "last_checked_at"
    t.text "last_output"
    t.string "woke_because"
    t.datetime "ended_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["chat_id"], name: "index_chat_waits_on_chat_id"
    t.index ["status", "wake_at"], name: "index_chat_waits_on_status_and_wake_at"
  end

  create_table "chats", force: :cascade do |t|
    t.integer "project_id", null: false
    t.integer "llm_model_id"
    t.string "llm_model_name"
    t.string "title"
    t.string "status", default: "idle", null: false
    t.text "error"
    t.boolean "auto_run", default: false, null: false
    t.json "activated_skills", default: [], null: false
    t.json "environment"
    t.datetime "last_message_at"
    t.datetime "archived_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "claude_session_id"
    t.integer "claude_model_server_id"
    t.integer "claude_session_message_id"
    t.string "effort", default: "medium", null: false
    t.float "claude_session_cost_usd"
    t.string "slug"
    t.boolean "title_custom", default: false, null: false
    t.boolean "slug_custom", default: false, null: false
    t.datetime "resumed_after_restart_at"
    t.boolean "draft", default: false, null: false
    t.boolean "auto_compact", default: true, null: false
    t.json "connector_ids", default: [], null: false
    t.boolean "notify_when_done", default: false, null: false
    t.datetime "active_since"
    t.integer "parent_id"
    t.integer "spawned_by_tool_call_id"
    t.string "turn_origin"
    t.boolean "awaiting_parent", default: false, null: false
    t.integer "last_reported_message_id"
    t.index ["claude_model_server_id"], name: "index_chats_on_claude_model_server_id"
    t.index ["llm_model_id"], name: "index_chats_on_llm_model_id"
    t.index ["parent_id"], name: "index_chats_on_parent_id"
    t.index ["project_id", "archived_at", "last_message_at"], name: "index_chats_on_project_id_and_archived_at_and_last_message_at"
    t.index ["project_id"], name: "index_chats_on_project_id"
    t.index ["slug"], name: "index_chats_on_slug", unique: true
  end

  create_table "cli_logins", force: :cascade do |t|
    t.string "code", null: false
    t.string "secret_digest", null: false
    t.string "machine", null: false
    t.integer "user_id"
    t.datetime "approved_at"
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["code"], name: "index_cli_logins_on_code", unique: true
    t.index ["secret_digest"], name: "index_cli_logins_on_secret_digest", unique: true
    t.index ["user_id"], name: "index_cli_logins_on_user_id"
  end

  create_table "cli_tokens", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "machine", null: false
    t.string "token_digest", null: false
    t.datetime "last_used_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_cli_tokens_on_token_digest", unique: true
    t.index ["user_id"], name: "index_cli_tokens_on_user_id"
  end

  create_table "connectors", force: :cascade do |t|
    t.string "name", null: false
    t.string "slug", null: false
    t.string "url", null: false
    t.string "auth", default: "oauth", null: false
    t.string "header_name"
    t.text "header_value"
    t.text "oauth_client"
    t.text "oauth_tokens"
    t.text "oauth_pending"
    t.string "status", default: "new", null: false
    t.text "error"
    t.json "server_info"
    t.text "instructions"
    t.json "tools", default: [], null: false
    t.json "tool_policies", default: {}, null: false
    t.datetime "refreshed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["slug"], name: "index_connectors_on_slug", unique: true
  end

  create_table "context_toggles", force: :cascade do |t|
    t.string "kind", null: false
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["kind", "name"], name: "index_context_toggles_on_kind_and_name", unique: true
  end

  create_table "hosts", force: :cascade do |t|
    t.string "name", null: false
    t.string "ssh"
    t.boolean "enabled", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "position", default: 0, null: false
    t.index ["name"], name: "index_hosts_on_name", unique: true
  end

  create_table "llm_models", force: :cascade do |t|
    t.integer "model_server_id", null: false
    t.string "model_id", null: false
    t.string "name"
    t.boolean "enabled", default: false, null: false
    t.boolean "missing", default: false, null: false
    t.integer "context_length"
    t.integer "max_context_length"
    t.integer "context_length_override"
    t.boolean "supports_tools"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.json "providers", default: [], null: false
    t.boolean "zero_retention", default: false, null: false
    t.float "input_price"
    t.float "output_price"
    t.boolean "default_model", default: false, null: false
    t.string "slug"
    t.boolean "summarizer_model", default: false, null: false
    t.boolean "auto_compact", default: true, null: false
    t.integer "auto_compact_at"
    t.string "lint_mode"
    t.index ["default_model"], name: "index_llm_models_on_one_default", unique: true, where: "default_model"
    t.index ["model_server_id", "model_id", "providers", "zero_retention"], name: "index_llm_models_uniquely", unique: true
    t.index ["model_server_id"], name: "index_llm_models_on_model_server_id"
    t.index ["slug"], name: "index_llm_models_on_slug", unique: true
    t.index ["summarizer_model"], name: "index_llm_models_on_one_summarizer", unique: true, where: "summarizer_model"
  end

  create_table "messages", force: :cascade do |t|
    t.integer "chat_id", null: false
    t.string "role", null: false
    t.text "content", default: "", null: false
    t.text "thinking"
    t.string "llm_model_name"
    t.integer "input_tokens"
    t.integer "output_tokens"
    t.integer "cached_tokens"
    t.integer "context_tokens"
    t.integer "context_length"
    t.float "tokens_per_second"
    t.datetime "first_token_at"
    t.datetime "last_token_at"
    t.boolean "interrupted", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.float "api_cost_usd"
    t.boolean "compacted", default: false, null: false
    t.text "instructions"
    t.string "trigger"
    t.integer "trigger_tokens"
    t.integer "summarizer_model_id"
    t.string "origin"
    t.index ["chat_id"], name: "index_messages_on_chat_id"
    t.index ["summarizer_model_id"], name: "index_messages_on_summarizer_model_id"
  end

  create_table "model_servers", force: :cascade do |t|
    t.string "name", null: false
    t.string "base_url"
    t.text "api_key"
    t.string "kind", null: false
    t.datetime "refreshed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "catalog_progress"
    t.string "catalog_error"
    t.string "config_dir"
    t.json "account"
    t.json "usage_limits"
    t.datetime "usage_limits_at"
    t.index ["name"], name: "index_model_servers_on_name", unique: true
  end

  create_table "project_widgets", force: :cascade do |t|
    t.integer "project_id", null: false
    t.string "kind", null: false
    t.integer "position", default: 0, null: false
    t.json "settings", default: {}, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["project_id", "position"], name: "index_project_widgets_on_project_id_and_position"
  end

  create_table "projects", force: :cascade do |t|
    t.integer "host_id", null: false
    t.string "key", null: false
    t.string "directory", null: false
    t.datetime "accessed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "widgets_set_up_at"
    t.json "connector_ids", default: [], null: false
    t.index ["host_id", "directory"], name: "index_projects_on_host_id_and_directory"
    t.index ["host_id", "key"], name: "index_projects_on_host_id_and_key", unique: true
  end

  create_table "queued_messages", force: :cascade do |t|
    t.integer "chat_id", null: false
    t.text "content", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "origin"
    t.index ["chat_id"], name: "index_queued_messages_on_chat_id"
  end

  create_table "ruby_processes", force: :cascade do |t|
    t.integer "host_id", null: false
    t.integer "project_id"
    t.integer "chat_id"
    t.string "name", null: false
    t.integer "pid"
    t.string "ruby"
    t.string "status", default: "running", null: false
    t.datetime "started_at", null: false
    t.datetime "last_activity_at"
    t.integer "scripts_count", default: 0, null: false
    t.integer "memory", limit: 8
    t.boolean "repl", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["chat_id"], name: "index_ruby_processes_on_chat_id"
    t.index ["host_id", "name", "status"], name: "index_ruby_processes_on_host_id_and_name_and_status"
    t.index ["host_id"], name: "index_ruby_processes_on_host_id"
    t.index ["project_id"], name: "index_ruby_processes_on_project_id"
  end

  create_table "scripts", force: :cascade do |t|
    t.string "tool", null: false
    t.string "status", null: false
    t.text "source", null: false
    t.text "source_run"
    t.json "lint"
    t.text "stdout"
    t.text "stderr"
    t.integer "exit_status"
    t.float "duration"
    t.text "note"
    t.string "model"
    t.string "host_name", null: false
    t.string "directory", null: false
    t.integer "chat_id"
    t.integer "tool_call_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.text "value"
    t.json "definitions"
    t.integer "ruby_process_id"
    t.index ["chat_id"], name: "index_scripts_on_chat_id"
    t.index ["ruby_process_id"], name: "index_scripts_on_ruby_process_id"
    t.index ["tool_call_id"], name: "index_scripts_on_tool_call_id"
  end

  create_table "search_providers", force: :cascade do |t|
    t.string "kind", null: false
    t.string "base_url"
    t.text "api_key"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["kind"], name: "index_search_providers_on_kind", unique: true
  end

  create_table "sessions", force: :cascade do |t|
    t.integer "user_id", null: false
    t.text "access_token"
    t.text "refresh_token"
    t.datetime "expires_at"
    t.datetime "checked_at", null: false
    t.string "ip_address"
    t.string "user_agent"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "settings", force: :cascade do |t|
    t.string "key", null: false
    t.json "value"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_settings_on_key", unique: true
  end

  create_table "tool_calls", force: :cascade do |t|
    t.integer "message_id", null: false
    t.string "call_id", null: false
    t.string "name", null: false
    t.json "arguments", default: {}, null: false
    t.string "status", default: "pending", null: false
    t.string "decision"
    t.text "reason"
    t.text "question"
    t.text "result"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["message_id", "call_id"], name: "index_tool_calls_on_message_id_and_call_id", unique: true
    t.index ["message_id"], name: "index_tool_calls_on_message_id"
  end

  create_table "trusted_media_hosts", force: :cascade do |t|
    t.string "domain", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["domain"], name: "index_trusted_media_hosts_on_domain", unique: true
  end

  create_table "users", force: :cascade do |t|
    t.string "sub", null: false
    t.string "name"
    t.string "email"
    t.string "role", null: false
    t.datetime "last_signed_in_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "auto_run", default: false, null: false
    t.json "keybindings", default: {}, null: false
    t.index ["sub"], name: "index_users_on_sub", unique: true
  end

  create_table "video_downloads", force: :cascade do |t|
    t.integer "project_id", null: false
    t.string "url", null: false
    t.string "status", default: "queued", null: false
    t.string "progress"
    t.text "error"
    t.json "upload_ids", default: [], null: false
    t.integer "chat_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["chat_id"], name: "index_video_downloads_on_chat_id"
    t.index ["project_id", "created_at"], name: "index_video_downloads_on_project_id_and_created_at"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "attachment_shares", "active_storage_attachments", column: "attachment_id", on_delete: :cascade
  add_foreign_key "catalog_endpoints", "model_servers"
  add_foreign_key "catalog_models", "model_servers"
  add_foreign_key "catalog_providers", "model_servers"
  add_foreign_key "chat_inputs", "chats", on_delete: :cascade
  add_foreign_key "chat_inputs", "projects", on_delete: :cascade
  add_foreign_key "chat_inputs", "users", on_delete: :cascade
  add_foreign_key "chat_slug_aliases", "chats"
  add_foreign_key "chat_waits", "chats", on_delete: :cascade
  add_foreign_key "chats", "chats", column: "parent_id", on_delete: :nullify
  add_foreign_key "chats", "llm_models", on_delete: :nullify
  add_foreign_key "chats", "model_servers", column: "claude_model_server_id", on_delete: :nullify
  add_foreign_key "chats", "projects", on_delete: :cascade
  add_foreign_key "cli_logins", "users"
  add_foreign_key "cli_tokens", "users"
  add_foreign_key "llm_models", "model_servers"
  add_foreign_key "messages", "chats", on_delete: :cascade
  add_foreign_key "messages", "llm_models", column: "summarizer_model_id", on_delete: :nullify
  add_foreign_key "project_widgets", "projects", on_delete: :cascade
  add_foreign_key "projects", "hosts", on_delete: :cascade
  add_foreign_key "queued_messages", "chats", on_delete: :cascade
  add_foreign_key "ruby_processes", "chats", on_delete: :cascade
  add_foreign_key "ruby_processes", "hosts", on_delete: :cascade
  add_foreign_key "ruby_processes", "projects", on_delete: :cascade
  add_foreign_key "sessions", "users"
  add_foreign_key "tool_calls", "messages", on_delete: :cascade
  add_foreign_key "video_downloads", "chats", on_delete: :nullify
  add_foreign_key "video_downloads", "projects", on_delete: :cascade

  # Virtual tables defined in this database.
  # Note that virtual tables may not work with other database engines. Be careful if changing database.
  create_virtual_table "history_search", "fts5", ["body", "kind UNINDEXED", "record_id UNINDEXED", "chat_id UNINDEXED", "created_at UNINDEXED", "tokenize = 'porter unicode61'"]
end
