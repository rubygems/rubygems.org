# frozen_string_literal: true

class RemoveStagedPublicKeysJob < ApplicationJob
  queue_as :default

  def perform(version:)
    StagedPublish.new(version).remove_public_keys
  end
end
