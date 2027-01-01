# frozen_string_literal: true

unless defined?(Avo::Pro)
  Rails.autoloaders.main.ignore(Rails.root.join("app/avo/cards"))
  Rails.autoloaders.main.ignore(Rails.root.join("app/avo/dashboards"))
  Rails.autoloaders.main.ignore(Rails.root.join("lib/admin/authorization_client.rb"))
end

Rails.autoloaders.once.inflector.inflect(
  "http" => "HTTP",
  "oidc" => "OIDC",
  "yaml_gemspec" => "YAMLGemspec"
)
