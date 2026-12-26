# frozen_string_literal: true

require "minitest/autorun"
require_relative "../lib/app_crashes_report"

class AppCrashesReportTest < Minitest::Test
  # Answers each path with recorded data, and fails on any other request or a missing filter.
  class FakeAppStoreConnect
    FILTERS = { "analyticsReportRequests" => { "filter[accessType]" => "ONGOING" },
                "instances" => { "filter[granularity]" => "DAILY" } }.freeze

    def initialize(answers) = @answers = answers

    def get_all(path, query = {})
      raise "#{path} was asked with #{query}" unless query == FILTERS.fetch(path.split("/").last, {})

      @answers.fetch(path)
    end
  end

  def gzip(text)
    io = StringIO.new("".b)
    Zlib::GzipWriter.new(io).tap { |gz| gz.write(text) }.close
    io.string
  end

  def report(answers, files = {})
    AppCrashesReport.new(FakeAppStoreConnect.new(answers), app_id: "app", download: files.method(:fetch))
  end

  def answers(instances)
    {
      "/v1/apps/app/analyticsReportRequests" => [{ "id" => "request" }],
      "/v1/analyticsReportRequests/request/reports" => [
        { "id" => "other", "attributes" => { "name" => "App Sessions Standard" } },
        { "id" => "crashes", "attributes" => { "name" => "App Crashes" } }
      ],
      "/v1/analyticsReports/crashes/instances" => instances,
      "/v1/analyticsReportInstances/new/segments" => [{ "attributes" => { "url" => "a" } }, { "attributes" => { "url" => "b" } }]
    }
  end

  def test_the_outline_names_the_newest_days_columns_and_never_a_number_from_the_file
    days = [{ "id" => "old", "attributes" => { "processingDate" => "2026-12-01" } },
            { "id" => "new", "attributes" => { "processingDate" => "2026-12-23" } }]
    files = { "a" => gzip("\uFEFFDate\tCrashes\n2026-12-22\t7919\n"), "b" => gzip("Date\tCrashes\n2026-12-22\t6421\n") }
    outline = report(answers(days), files).outline
    assert_equal ["App Crashes: 2 daily files, 2026-12-01 to 2026-12-23", "  columns: Date | Crashes"], outline
  end

  def test_rows_come_from_every_segment_and_keep_empty_cells
    files = { "a" => gzip("Date\tCrashes\tNote\n2026-12-22\t3\t\n"), "b" => gzip("Date\tCrashes\tNote\n") }
    assert_equal [{ "Date" => "2026-12-22", "Crashes" => "3", "Note" => "" }], report(answers([]), files).rows("new")
  end

  def test_an_address_that_cannot_be_read_never_reaches_the_error
    error = assert_raises(AppStoreListing::Error) { AppCrashesReport.http_get("https://example.test/a b?signature=secret") }
    assert_equal "Apple's report file could not be read (URI::InvalidURIError)", error.message
    assert_nil error.cause
  end

  def test_no_report_and_no_days_are_said_plainly
    assert_equal ["App Crashes: 0 daily files"], report(answers([])).outline
    assert_equal ['Apple has no "App Crashes" report for this app yet.'],
                 report("/v1/apps/app/analyticsReportRequests" => []).outline
  end
end
