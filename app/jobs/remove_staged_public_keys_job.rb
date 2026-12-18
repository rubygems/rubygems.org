# frozen_string_literal: true

class RemoveStagedPublicKeysJob < ApplicationJob
  queue_as :default

  def perform(version:)
    version.remove_staged_public_keys!
  end
end
