# frozen_string_literal: true

require_relative "app_store_listing"

# Reads what TestFlight knows about a build's crashes, for the App Store workflow (app_store_candidate.rb decides
# what to do with it, and says why the gate's 12-hour wait and its override are gone).
#
# iOS 1.2 and 1.2.1 crashed at launch on every iPhone, and TestFlight already knew: builds 171 and 174 reported 4 and
# 3 crashes (GET /v1/builds/{id}/metrics/betaBuildUsages) and Ari sent crash feedback from 150, 171 and 174
# (GET /v1/apps/{id}/betaFeedbackCrashSubmissions?filter[build]=...). Xcode Organizer diagnostic signatures (hangs,
# disk writes, launch time) are read too; Apple has them only for some builds and answers 404 for others.
module TestflightCrashGate
  # Reads one build's facts from App Store Connect.
  class Reader
    def initialize(client, app_id:)
      @client = client
      @app_id = app_id
    end

    # An App Store Connect error becomes "readError", which stops the run: the next hourly run reads again.
    def facts(build_id)
      build = @client.get("/v1/builds/#{build_id}")["data"]
      { "buildId" => build_id, "buildNumber" => build.dig("attributes", "version"),
        "uploadedDate" => build.dig("attributes", "uploadedDate"), "usage" => usage(build_id),
        "crashFeedback" => crash_feedback(build_id), "signatures" => signatures(build_id) }
    rescue AppStoreListing::Error => e
      { "buildId" => build_id, "buildNumber" => build&.dig("attributes", "version") || build_id, "readError" => e.message[0, 300] }
    end

    private

    def usage(build_id)
      points = Array(@client.get("/v1/builds/#{build_id}/metrics/betaBuildUsages")["data"]).flat_map { |d| Array(d["dataPoints"]) }
      return nil if points.empty?

      %w[installCount crashCount sessionCount].to_h { |key| [key, points.sum { |p| p.dig("values", key).to_i }] }
    end

    def crash_feedback(build_id)
      @client.get_all("/v1/apps/#{@app_id}/betaFeedbackCrashSubmissions", "filter[build]" => build_id).size
    end

    # Apple answers 404 for a build it has no Organizer data for.
    def signatures(build_id)
      @client.get("/v1/builds/#{build_id}/diagnosticSignatures").fetch("data", []).map do |s|
        a = s["attributes"] || {}
        { "type" => a["diagnosticType"], "weight" => a["weight"], "signature" => a["signature"] }
      end
    rescue AppStoreListing::Error => e
      raise unless e.message.include?("HTTP 404")

      []
    end
  end
end
