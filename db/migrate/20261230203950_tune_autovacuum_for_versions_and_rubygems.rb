# frozen_string_literal: true

class TuneAutovacuumForVersionsAndRubygems < ActiveRecord::Migration[8.1]
  SETTINGS = {
    versions: {
      autovacuum_vacuum_scale_factor: 0.005,
      autovacuum_vacuum_insert_scale_factor: 0.01,
      autovacuum_analyze_scale_factor: 0.02
    },
    rubygems: {
      autovacuum_vacuum_scale_factor: 0,
      autovacuum_vacuum_threshold: 1000,
      autovacuum_vacuum_insert_scale_factor: 0.01
    }
  }.freeze

  def up
    SETTINGS.each do |table, settings|
      options = settings.map { |name, value| "#{name} = #{value}" }.join(", ")
      safety_assured { execute "ALTER TABLE #{table} SET (#{options})" }
    end
  end

  def down
    SETTINGS.each do |table, settings|
      safety_assured { execute "ALTER TABLE #{table} RESET (#{settings.keys.join(', ')})" }
    end
  end
end
