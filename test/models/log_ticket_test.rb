# frozen_string_literal: true

require "test_helper"

class LogTicketTest < ActiveSupport::TestCase
  setup do
    @log_ticket = LogTicket.create!(directory: "test", key: "foo", status: "pending")
  end

  should "not allow duplicate directory and key" do
    assert_raise ActiveRecord::RecordNotUnique do
      LogTicket.create!(directory: "test", key: "foo")
    end
  end

  should "allow different keys for the same directory" do
    assert_nothing_raised do
      LogTicket.create!(directory: "test", key: "bar")
      LogTicket.create!(directory: "test", key: "baz")
    end
  end

  context "#pop" do
    setup do
      LogTicket.create!(directory: "test/2", key: "bar", status: "pending")
    end

    context "without any key" do
      should "pop the first inputed" do
        ticket = LogTicket.pop

        assert_equal "foo", ticket.key
      end
    end

    context "with a key" do
      should "pop the key" do
        ticket = LogTicket.pop(key: "bar")

        assert_equal "bar", ticket.key
      end
    end

    context "with a directory" do
      should "pop the first entry" do
        LogTicket.create!(directory: "test/2", key: "boo", status: "pending")

        ticket = LogTicket.pop(directory: "test/2")

        assert_equal "bar", ticket.key
      end
    end

    should "change the status" do
      ticket = LogTicket.pop

      assert_equal "processing", ticket.status
    end

    should "return nil after no more items are in the queue" do
      2.times { LogTicket.pop }

      assert_nil LogTicket.pop
    end
  end

  context "#pop_batch" do
    setup do
      @second = LogTicket.create!(directory: "test/2", key: "bar", status: "pending")
      @third = LogTicket.create!(directory: "test/2", key: "baz", status: "pending")
      @processed = LogTicket.create!(directory: "test/2", key: "done", status: "processed")
    end

    should "prioritize the requested ticket and fill up to limit with pending tickets" do
      tickets = LogTicket.pop_batch(limit: 2, key: "baz", directory: "test/2")

      assert_equal [@third, @log_ticket], tickets
      assert(tickets.all? { |t| t.processing? && !t.changed? })
      assert_equal "processing", @third.reload.status
      assert_equal "processing", @log_ticket.reload.status
      assert_equal "pending", @second.reload.status
      assert_equal "processed", @processed.reload.status
    end

    should "pop remaining pending tickets when the requested ticket is already processed" do
      tickets = LogTicket.pop_batch(limit: 2, key: "done", directory: "test/2")

      assert_equal [@log_ticket, @second], tickets
      assert_equal "pending", @third.reload.status
    end
  end

  context "fs" do
    context "local" do
      setup do
        @log_ticket.update!(backend: "local", key: "sample_logs/fastly-fake.log")
        @sample_log = Rails.root.join("test", "sample_logs", "fastly-fake.log").read
      end

      should "return a local fs" do
        assert_kind_of RubygemFs::Local, @log_ticket.fs
      end

      should "set the right base directory" do
        assert_equal Rails.root.join("test"), @log_ticket.fs.base_dir
      end

      should "body return the file body" do
        assert_equal @sample_log, @log_ticket.body
      end
    end

    context "s3" do
      setup do
        @log_ticket.update!(backend: "s3", key: "sample_logs/fastly-fake.log")
        @sample_log = Rails.root.join("test", "sample_logs", "fastly-fake.log").read
        Aws.config[:s3] = {
          stub_responses: { get_object: { body: @sample_log } }
        }
      end

      should "return a s3 fs" do
        assert_kind_of RubygemFs::S3, @log_ticket.fs
      end

      should "set the right bucket" do
        assert_equal "test", @log_ticket.fs.bucket
      end

      should "body return the file body" do
        assert_equal @sample_log, @log_ticket.body
      end
    end
  end
end
