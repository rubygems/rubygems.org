# frozen_string_literal: true

require "test_helper"

class FastlyLogProcessorJobTest < ActiveJob::TestCase
  include SearchKickHelper

  setup do
    @sample_log = Rails.root.join("test", "sample_logs", "fastly-fake.log").read

    @sample_log_counts = {
      "bundler-1.10.6" => 2,
      "json-1.8.3-java" => 2,
      "json-1.8.3" => 1,
      "json-1.8.2" => 4,
      "no-such-gem-1.2.3" => 1
    }
    @log_ticket = LogTicket.create!(backend: "s3", directory: "test-bucket", key: "fastly-fake.log", status: "pending")

    Aws.config[:s3] = {
      stub_responses: { get_object: { body: @sample_log } }
    }
    @processor = FastlyLogProcessor.new("test-bucket", "fastly-fake.log")
    @job = FastlyLogProcessorJob.new(bucket: "test-bucket", key: "fastly-fake.log")
    create(:gem_download)
  end

  teardown do
    # Remove stubbed response
    Aws.config.delete(:s3)
  end

  context "#download_counts" do
    should "process file from s3" do
      assert_equal @sample_log_counts, @processor.download_counts(@log_ticket)
    end

    should "process file from local fs" do
      @log_ticket.update(backend: "local", directory: "test/sample_logs")

      assert_equal @sample_log_counts, @processor.download_counts(@log_ticket)
    end

    should "fail if dont find the file" do
      @log_ticket.update(backend: "local", directory: "foobar")
      assert_raises FastlyLogProcessor::LogFileNotFoundError do
        @processor.download_counts(@log_ticket)
      end
    end
  end

  context "with gem data" do
    setup do
      # Create some gems to match the values in the sample log
      bundler = create(:rubygem, name: "bundler")
      json = create(:rubygem, name: "json")

      create(:version, rubygem: bundler, number: "1.10.6")
      create(:version, rubygem: json, number: "1.8.3", platform: "java")
      create(:version, rubygem: json, number: "1.8.3")
      create(:version, rubygem: json, number: "1.8.2")

      bundler.reindex(refresh: true)
      json.reindex(refresh: true)
    end

    context "#perform" do
      should "not double count" do
        json = Rubygem.find_by_name("json")

        assert_equal 0, GemDownload.count_for_rubygem(json.id)
        3.times { @job.perform_now }

        assert_equal 7, es_downloads(json.id)
        assert_equal 7, GemDownload.count_for_rubygem(json.id)
      end

      should "update download counts" do
        @job.perform_now
        @sample_log_counts
          .each do |name, expected_count|
          version = Version.find_by(full_name: name)
          next unless version
          count = GemDownload.find_by(rubygem_id: version.rubygem.id, version_id: version.id).count

          assert_equal expected_count, count, "invalid value for #{name}"
        end

        json = Rubygem.find_by_name("json")

        assert_equal 7, GemDownload.count_for_rubygem(json.id)
        assert_equal 7, es_downloads(json.id)
        assert_equal "processed", @log_ticket.reload.status
      end

      should "not run if already processed" do
        json = Rubygem.find_by_name("json")

        assert_equal 0, json.downloads
        assert_equal 0, es_downloads(json.id)
        @log_ticket.update(status: "processed")
        @job.perform_now

        assert_equal 0, es_downloads(json.id)
        assert_equal 0, json.downloads
      end

      should "not mark as processed if anything fails" do
        @processor.class.any_instance.stubs(:download_counts).raises("woops")

        assert_kind_of RuntimeError, @job.perform_now

        refute_equal "processed", @log_ticket.reload.status
        assert_equal "failed", @log_ticket.reload.status
      end

      should "not re-process if it failed" do
        @processor.class.any_instance.stubs(:download_counts).raises("woops")

        assert_kind_of RuntimeError, @job.perform_now

        @job.perform_now
        json = Rubygem.find_by_name("json")

        assert_equal 0, json.downloads
        assert_equal 0, es_downloads(json.id)
      end

      should "coalesce pending tickets into a single bulk update" do
        second_ticket = LogTicket.create!(backend: "s3", directory: "test-bucket", key: "fastly-fake.2.log", status: "pending")
        second_log = @sample_log.lines.first(3).join
        Aws.config[:s3] = {
          stub_responses: {
            get_object: lambda { |context|
              body = context.params[:key] == "fastly-fake.2.log" ? second_log : @sample_log
              { body: body }
            }
          }
        }

        lock_queries = 0
        bulk_calls = 0
        original_bulk = Searchkick.client.method(:bulk)
        Searchkick.client.stubs(:bulk).with do |**kwargs|
          bulk_calls += 1
          original_bulk.call(**kwargs)
          true
        end

        callback = lambda do |_name, _start, _finish, _id, payload|
          lock_queries += 1 if payload[:sql].include?("gem_downloads") && payload[:sql].include?("FOR UPDATE")
        end

        ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
          @job.perform_now
        end

        assert_equal 1, lock_queries
        assert_equal 1, bulk_calls
        assert_equal "processed", @log_ticket.reload.status
        assert_equal 10, @log_ticket.processed_count
        assert_equal "processed", second_ticket.reload.status
        assert_equal 3, second_ticket.processed_count
        assert_equal 4, GemDownload.count_for_rubygem(Rubygem.find_by_name("bundler").id)
        assert_equal 8, GemDownload.count_for_rubygem(Rubygem.find_by_name("json").id)
        assert_equal 8, es_downloads(Rubygem.find_by_name("json").id)
        assert_equal 12, GemDownload.total_count
      end

      should "re-enqueue with the next pending ticket when pending tickets remain after a batch" do
        second_ticket = LogTicket.create!(backend: "s3", directory: "test-bucket", key: "fastly-fake.2.log", status: "pending")
        third_ticket = LogTicket.create!(backend: "s3", directory: "test-bucket", key: "fastly-fake.3.log", status: "pending")

        stub_const(FastlyLogProcessor, :BATCH_SIZE, 2) do
          assert_enqueued_with(job: FastlyLogProcessorJob, args: [bucket: "test-bucket", key: "fastly-fake.3.log"]) do
            @job.perform_now
          end
        end

        assert_equal "processed", @log_ticket.reload.status
        assert_equal "processed", second_ticket.reload.status
        assert_equal "pending", third_ticket.reload.status
      end

      should "process valid tickets in a batch when another ticket fails to download" do
        bad_ticket = LogTicket.create!(backend: "local", directory: "foobar", key: "missing.log", status: "pending")

        assert_kind_of FastlyLogProcessor::LogFileNotFoundError, @job.perform_now

        assert_equal "processed", @log_ticket.reload.status
        assert_equal 10, @log_ticket.processed_count
        assert_equal "failed", bad_ticket.reload.status
        assert_nil bad_ticket.processed_count
        assert_equal 7, GemDownload.count_for_rubygem(Rubygem.find_by_name("json").id)
        assert_equal 7, es_downloads(Rubygem.find_by_name("json").id)
      end

      should "preserve download error and continue batch if marking a failed ticket raises" do
        bad_ticket = LogTicket.create!(backend: "local", directory: "foobar", key: "missing.log", status: "pending")
        popped_tickets = LogTicket.pop_batch(limit: 2, key: "missing.log", directory: "foobar")
        popped_tickets.first.stubs(:reload).raises(ActiveRecord::StatementInvalid, "cleanup failed")
        LogTicket.stubs(:pop_batch).returns(popped_tickets)

        assert_kind_of FastlyLogProcessor::LogFileNotFoundError, @job.perform_now

        assert_equal "processed", @log_ticket.reload.status
        assert_equal "processing", bad_ticket.reload.status
        assert_equal 7, GemDownload.count_for_rubygem(Rubygem.find_by_name("json").id)
      end

      should "update the processed count" do
        @job.perform_now

        assert_equal 10, @log_ticket.reload.processed_count
      end

      should "update the total gem count" do
        assert_equal 0, GemDownload.total_count
        @job.perform_now

        assert_equal 9, GemDownload.total_count
      end

      should "not run version lookups or OpenSearch bulk updates while holding the gem_downloads lock" do
        baseline_tx = ActiveRecord::Base.connection.open_transactions
        queries_in_lock = []
        bulk_tx_depths = []

        original_bulk = Searchkick.client.method(:bulk)
        Searchkick.client.stubs(:bulk).with do |**kwargs|
          bulk_tx_depths << ActiveRecord::Base.connection.open_transactions
          original_bulk.call(**kwargs)
          true
        end

        callback = lambda do |_name, _start, _finish, _id, payload|
          next if payload[:name] == "SCHEMA"

          queries_in_lock << payload[:sql] if ActiveRecord::Base.connection.open_transactions > baseline_tx
        end

        ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
          @job.perform_now
        end

        assert_equal [baseline_tx], bulk_tx_depths
        assert(queries_in_lock.any? { |sql| sql.include?('UPDATE "gem_downloads"') })
        refute queries_in_lock.any? { |sql| sql.include?('FROM "versions"') },
               "Expected no version queries inside with_lock, got: #{queries_in_lock.grep(/FROM "versions"/).inspect}"
        assert_equal 7, es_downloads(Rubygem.find_by_name("json").id)
        assert_equal "processed", @log_ticket.reload.status
      end

      should "mark ticket processed without locking gem_downloads when no versions match" do
        @processor.class.any_instance.stubs(:download_counts).returns({ "no-such-gem-1.2.3" => 3 })
        lock_queries = []
        callback = lambda do |_name, _start, _finish, _id, payload|
          lock_queries << payload[:sql] if payload[:sql].include?("gem_downloads") && payload[:sql].include?("FOR UPDATE")
        end

        ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
          @job.perform_now
        end

        assert_empty lock_queries
        assert_equal "processed", @log_ticket.reload.status
        assert_equal 3, @log_ticket.processed_count
      end

      should "keep ticket processed if search index sync fails unexpectedly after commit" do
        GemDownload.stubs(:sync_search_index).raises(RuntimeError, "unexpected es error")

        assert_kind_of RuntimeError, @job.perform_now

        assert_equal "processed", @log_ticket.reload.status
        assert_equal 9, GemDownload.total_count
      end

      should "mark tickets failed if updating a ticket fails inside with_lock" do
        second_ticket = LogTicket.create!(backend: "s3", directory: "test-bucket", key: "fastly-fake.2.log", status: "pending")
        popped_tickets = LogTicket.pop_batch(limit: 2, key: "fastly-fake.log", directory: "test-bucket")
        popped_tickets.last.define_singleton_method(:_update_record) do |*args|
          raise ActiveRecord::Deadlocked if processed?

          super(*args)
        end
        LogTicket.stubs(:pop_batch).returns(popped_tickets)

        assert_kind_of ActiveRecord::Deadlocked, @job.perform_now

        @log_ticket.reload
        second_ticket.reload

        assert_equal "failed", @log_ticket.status
        assert_nil @log_ticket.processed_count
        assert_equal "failed", second_ticket.status
        assert_nil second_ticket.processed_count
        assert_equal 0, GemDownload.total_count
      end

      should "preserve the original error if claiming tickets and checking pending tickets both fail" do
        LogTicket.stubs(:pop_batch).raises(RuntimeError, "claim failed")
        LogTicket.stubs(:pending).raises(RuntimeError, "pending check failed")

        error = @job.perform_now

        assert_kind_of RuntimeError, error
        assert_equal "claim failed", error.message
      end

      should "cap retry wait for ConcurrencyExceededError" do
        freeze_time do
          @job.executions = 5
          @job.exception_executions = { "[GoodJob::ActiveJobExtensions::Concurrency::ConcurrencyExceededError]" => 4 }
          @job.stubs(:perform).raises(GoodJob::ActiveJobExtensions::Concurrency::ConcurrencyExceededError)

          @job.perform_now

          assert_equal 1, enqueued_jobs.size
          wait = Time.zone.at(enqueued_jobs.last[:at]) - Time.current

          assert_operator wait, :>=, 15.seconds
          assert_operator wait, :<=, 20.seconds
        end
      end
    end
  end
end
