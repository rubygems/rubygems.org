# frozen_string_literal: true

class LogTicket < ApplicationRecord
  enum :backend, { s3: 0, local: 1 }
  enum :status, %i[pending processing failed processed].index_with(&:to_s)

  def self.pop(key: nil, directory: nil)
    scope = pending.limit(1).lock(true).order(:id)
    scope = scope.where(key: key) if key
    scope = scope.where(directory: directory) if directory
    scope.take!.tap do |ticket|
      ticket.update_column(:status, "processing")
    end
  rescue ActiveRecord::RecordNotFound
    nil # no ticket in queue found by `take!` call
  end

  def self.pop_batch(limit:, key: nil, directory: nil)
    return [] if limit <= 0

    transaction do
      tickets = lock_pending_tickets(limit:, key:, directory:)
      mark_processing(tickets) if tickets.any?
      tickets
    end
  end

  private_class_method def self.lock_pending_tickets(limit:, key:, directory:)
    tickets = []
    if key || directory
      scope = pending.lock("FOR UPDATE SKIP LOCKED").order(:id).limit(1)
      scope = scope.where(key: key) if key
      scope = scope.where(directory: directory) if directory
      tickets.concat(scope.to_a)
    end

    remaining = limit - tickets.size
    return tickets unless remaining.positive?

    scope = pending.lock("FOR UPDATE SKIP LOCKED").order(:id).limit(remaining)
    scope = scope.where.not(id: tickets.map(&:id)) if tickets.any?
    tickets.concat(scope.to_a)
  end

  private_class_method def self.mark_processing(tickets)
    where(id: tickets.map(&:id)).update_all(status: "processing")
    tickets.each do |ticket|
      ticket.write_attribute(:status, "processing")
      ticket.clear_attribute_changes(["status"])
    end
  end

  def fs
    @fs ||=
      if s3?
        RubygemFs::S3.new(bucket: directory)
      else
        RubygemFs::Local.new(directory)
      end
  end

  def body
    fs.get(key)
  end
end
