# frozen_string_literal: true

require "json"

# Which commit each TestFlight build came from, kept as GitHub deployments in the testflight-builds environment.
#
# The App Store workflow sends only builds it finds on main under a tag named for the build's number. TestFlight
# cannot push that tag: GitHub refuses GITHUB_TOKEN any new ref at a commit whose workflow files differ from the ones
# it compares them with (ourostack/anyhoo's scripts/ci-testflight-builds.py has the runs that showed it). A deployment
# names a commit without making a ref, so a job with `deployments: write` records the build, and the App Store
# workflow turns the records into tags in its own clone. iPhone and Mac count builds separately, so each record and
# each tag carries its platform: testflight/ios/<build> and testflight/mac/<build>.
module TestflightBuilds
  ENVIRONMENT = "testflight-builds"
  TASK = "testflight:build"
  PLATFORMS = %w[ios mac].freeze
  SHA = /\A[0-9a-f]{40}\z/

  module_function

  def tag(platform, build)
    "testflight/#{platform}/#{build}"
  end

  # The body of the deployment that records one build.
  def deployment_body(platform, build, sha)
    raise ArgumentError, "platform #{platform.inspect} (ios or mac)" unless PLATFORMS.include?(platform)
    raise ArgumentError, "build number #{build.inspect}" unless build.to_s.match?(/\A[1-9][0-9]*\z/)
    raise ArgumentError, "commit #{sha.inspect} (a whole SHA is needed)" unless sha.to_s.match?(SHA)

    { ref: sha, environment: ENVIRONMENT, task: TASK, payload: { platform: platform, build: build.to_i },
      description: "#{platform == 'ios' ? 'iPhone and iPad' : 'Mac'} build #{build}", auto_merge: false,
      required_contexts: [], transient_environment: false, production_environment: false }
  end

  # [[platform, build, sha]] of the recorded builds, in the order given (GitHub lists the newest first), skipping any
  # deployment that isn't one. No filter_map: the Swift tests run this with macOS's own Ruby 2.6.
  def builds(deployments)
    deployments.map do |deployment|
      payload = deployment["payload"]
      payload = parse(payload) if payload.is_a?(String)
      next unless payload.is_a?(Hash) && deployment["task"] == TASK

      platform, build, sha = payload["platform"], payload["build"], deployment["sha"].to_s
      [platform, build, sha] if PLATFORMS.include?(platform) && build.is_a?(Integer) && build.positive? && sha.match?(SHA)
    end.compact
  end

  # [tags to make as [tag, sha], warnings], given the recorded builds and the clone's tags as { tag => sha }.
  def plan(recorded, existing)
    make = []
    warnings = []
    seen = {}
    recorded.each do |platform, build, sha|
      name = tag(platform, build)
      if seen.key?(name)
        warnings << "#{name} is recorded at both #{seen[name][0, 7]} and #{sha[0, 7]}; the newest record, #{seen[name][0, 7]}, is used." if seen[name] != sha
        next
      end
      seen[name] = sha
      have = existing[name]
      if have.nil?
        make << [name, sha]
      elsif have != sha
        warnings << "#{name} is tagged at #{have[0, 7]} but recorded at #{sha[0, 7]}; the tag is kept."
      end
    end
    [make, warnings]
  end

  def parse(text)
    JSON.parse(text)
  rescue JSON::ParserError
    nil
  end
end
