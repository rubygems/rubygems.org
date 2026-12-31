# frozen_string_literal: true

class StagedPublish::Base
  attr_reader :version, :message, :code

  def initialize(version)
    @version = version
  end

  private

  delegate :rubygem, to: :version

  def notify(message, code) # rubocop:disable Naming/PredicateMethod
    @message = message
    @code    = code
    false
  end
end
