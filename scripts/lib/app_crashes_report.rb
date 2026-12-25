# frozen_string_literal: true

require "net/http"
require "stringio"
require "zlib"
require_relative "app_store_listing"

# Reads Apple's daily "App Crashes" report, which counts crashes on App Store installs (TestFlight counts only
# testers), from the App Store Connect Analytics Reports API:
#   report request -> report -> daily instance -> segments, each a signed URL to a gzipped, tab-separated file.
# Spoonjoy asked Apple to keep producing it on 2026-11-15.
class AppCrashesReport
  NAME = "App Crashes"

  def self.http_get(url)
    response = Net::HTTP.get_response(URI(url))
    raise AppStoreListing::Error, "Apple's report file answered HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

    response.body
  rescue AppStoreListing::Error
    raise
  rescue StandardError => e
    # The address is signed, and some errors (a bad URI) repeat it, so only the kind of error is passed on.
    raise AppStoreListing::Error, "Apple's report file could not be read (#{e.class})", cause: nil
  end

  # The rows of one file, each a hash by column name. Apple's files are UTF-8, tab-separated, with a header line.
  def self.parse(gzipped)
    lines = Zlib::GzipReader.new(StringIO.new(gzipped)).read.force_encoding("UTF-8").delete_prefix("\uFEFF").lines(chomp: true)
    columns = lines.shift.to_s.split("\t")
    lines.reject(&:empty?).map { |line| columns.zip(line.split("\t", -1)).to_h }
  end

  def initialize(asc, app_id:, download: AppCrashesReport.method(:http_get))
    @asc = asc
    @app_id = app_id
    @download = download
  end

  # Apple's reports named "App Crashes…", from the requests that keep producing (ONGOING).
  def reports
    requests = @asc.get_all("/v1/apps/#{@app_id}/analyticsReportRequests", "filter[accessType]" => "ONGOING")
    requests.flat_map { |request| @asc.get_all("/v1/analyticsReportRequests/#{request['id']}/reports") }
            .select { |report| report.dig("attributes", "name").to_s.start_with?(NAME) }
  end

  # A report's daily instances, newest first.
  def daily_instances(report_id)
    @asc.get_all("/v1/analyticsReports/#{report_id}/instances", "filter[granularity]" => "DAILY")
        .sort_by { |instance| instance.dig("attributes", "processingDate").to_s }.reverse
  end

  def rows(instance_id)
    @asc.get_all("/v1/analyticsReportInstances/#{instance_id}/segments").flat_map do |segment|
      AppCrashesReport.parse(@download.call(segment.dig("attributes", "url")))
    end
  end

  # What the reports look like: names, days and columns. It leaves out every number, and how many rows there are, which
  # hints at how many crashes: this repository's logs are public.
  def outline
    found = reports
    return ["Apple has no \"#{NAME}\" report for this app yet."] if found.empty?

    found.flat_map do |report|
      instances = daily_instances(report["id"])
      days = instances.map { |instance| instance.dig("attributes", "processingDate") }
      lines = ["#{report.dig('attributes', 'name')}: #{days.size} daily files#{days.empty? ? '' : ", #{days.last} to #{days.first}"}"]
      next lines if instances.empty?

      newest = rows(instances.first["id"])
      lines << (newest.empty? ? "  the newest file is empty" : "  columns: #{newest.first.keys.join(' | ')}")
    end
  end
end
