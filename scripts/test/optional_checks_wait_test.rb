# frozen_string_literal: true

# Run: ruby scripts/test/optional_checks_wait_test.rb
#
# The account has only a few macOS runners, so a pull request starts the required macOS checks and no others. The
# optional ones (Journeys, Feel, Beta SDK, the App Intents X-ray, browser sign-in) run on main after TestFlight, and by
# hand on a branch. These tests hold the workflows to that shape.
require "json"
require "minitest/autorun"
require "open3"
require "tmpdir"
require "yaml"
require_relative "../daily-walks"

class OptionalChecksWaitTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  WORKFLOWS = File.join(ROOT, ".github/workflows")
  # Native's job ids for the checks main's branch protection requires.
  REQUIRED_JOBS = {
    "contracts" => "Contracts",
    "swift-tests" => "Swift tests",
    "app-bundle" => "App bundle"
  }.freeze
  OPTIONAL_WORKFLOWS = %w[journeys.yml launch-smoke.yml feel.yml beta-sdk.yml app-intents-xray.yml browser-sign-in-simulator.yml].freeze

  def workflow(name)
    YAML.safe_load(File.read(File.join(WORKFLOWS, name)), aliases: true)
  end

  # YAML 1.1 reads the bare key `on` as true.
  def triggers(doc)
    on = doc.fetch(true)
    on.is_a?(Hash) ? on : Array(on).to_h { |event| [event, nil] }
  end

  def native_jobs
    workflow("native.yml").fetch("jobs")
  end

  def runs_on_macos?(doc)
    doc.fetch("jobs").values.any? { |job| job["runs-on"].to_s.match?(/\A(xcode-|macos)/) }
  end

  def test_required_job_names_match_branch_protection
    REQUIRED_JOBS.each do |id, name|
      assert_equal name, native_jobs.fetch(id).fetch("name"), "Native job #{id} is a required check by its name"
    end
  end

  # A git fetch that said nothing for five minutes got a required check cancelled, which kept its pull request out of the
  # merge queue (#769). Checkout sets no time limit of its own, so the step needs one, and a second attempt after it.
  def test_a_stalled_checkout_gets_a_second_attempt_in_every_required_check
    required = REQUIRED_JOBS.keys.flat_map { |id| [id, *native_jobs.fetch(id)["needs"]] }.uniq
    jobs = native_jobs.slice(*required).merge(workflow("changelog.yml").fetch("jobs"), workflow("actions.yml").fetch("jobs"))
    jobs.each do |id, job|
      first, second, *others = job.fetch("steps").select { |step| step["uses"].to_s.start_with?("actions/checkout@") }
      assert_equal [first, second], job.fetch("steps").first(2), "#{id}: both attempts come before everything else"
      assert_empty others, id
      assert_equal [1, true], first.values_at("timeout-minutes", "continue-on-error"), "#{id}: the first attempt gives up after a minute"
      assert_equal "steps.#{first.fetch('id')}.outcome == 'failure'", second["if"], "#{id}: the second runs only when the first failed"
      refute second.key?("continue-on-error"), "#{id}: a second failure stops the job"
      assert_equal first.values_at("uses", "with"), second.values_at("uses", "with"), "#{id}: both attempts check out the same thing"
    end
  end

  # From 24 to 26 December 2026 pull requests asked for 638 optional macOS jobs. 32 got a Mac, and the queue they made
  # kept main's own waiting for a day (#685).
  def test_a_pull_request_starts_no_macos_job_but_the_required_ones
    macos = native_jobs.select { |_, job| job["uses"] || job["runs-on"].to_s.match?(/xcode-|macos/) }
    assert_empty macos.keys - REQUIRED_JOBS.keys, "run it on main from after-testflight.yml"
    Dir[File.join(WORKFLOWS, "*.yml")].sort.each do |path|
      name = File.basename(path)
      next if name == "native.yml"

      doc = YAML.safe_load(File.read(path), aliases: true)
      called = doc.fetch("jobs").values.filter_map { |job| job["uses"] }.grep(%r{\A\./}).map { |uses| workflow(File.basename(uses)) }
      next unless [doc, *called].any? { |candidate| runs_on_macos?(candidate) }

      fix = "#{name} runs on macOS: drop its pull_request trigger, add workflow_call, and call it from after-testflight.yml"
      events = triggers(doc).keys
      refute_includes events, "pull_request", fix
      refute_includes events, "pull_request_target", fix
    end
  end

  # Each Mac a check asks for waits its turn in main's lane, and GitHub often never gives one. Beta SDK asked four times
  # for about 15 minutes of work, and no run from 27 to 30 December 2026 gave every answer (#685).
  def test_beta_sdk_asks_for_one_mac
    jobs = workflow("beta-sdk.yml").fetch("jobs")
    assert_equal 1, jobs.size, "build every version in one job (scripts/build-beta-sdks.rb)"
    refute jobs.values.first.key?("strategy"), "a matrix asks for a Mac for each version"
  end

  def test_optional_workflows_are_callable_and_never_start_on_their_own_for_main
    OPTIONAL_WORKFLOWS.each do |name|
      on = triggers(workflow(name))
      assert_equal %w[workflow_call workflow_dispatch], on.keys.sort, "#{name}: main calls it, and anybody can start it on a branch"
      refute workflow(name).key?("concurrency"), "#{name}: its jobs' lanes put them in order"
    end
  end

  # A fix's new check can be shown failing and then passing for one Mac each time, not eight.
  def test_one_journeys_job_can_run_alone
    doc = workflow("journeys.yml")
    choices = triggers(doc).dig("workflow_dispatch", "inputs", "only", "options") - ["all"]
    macos = doc.fetch("jobs").values.select { |job| job["runs-on"] == "xcode-27" }
    assert_equal choices.sort, macos.map { |job| job.fetch("if")[/contains\('all (\w+)', inputs\.only \|\| 'all'\)/, 1] }.sort
  end

  # Native -> TestFlight -> after-testflight.yml: on main, optional work takes a runner only once TestFlight is done.
  def test_main_runs_optional_workflows_after_testflight
    doc = workflow("after-testflight.yml")
    assert_equal({ "workflows" => ["TestFlight"], "types" => ["completed"], "branches" => ["main"] }, triggers(doc).fetch("workflow_run"))
    # One running, never cancelled; a newer commit's run replaces one still waiting, so lane c never piles up.
    # A dispatched TestFlight's run skips itself, so it gets its own group and never replaces main's waiting run.
    # No queue key: the default keeps one waiting run; queue: max would pile them up again.
    assert_equal({ "group" => "after-testflight-${{ github.event.workflow_run.event == 'workflow_run' && 'main' || github.run_id }}",
                   "cancel-in-progress" => false }, doc.fetch("concurrency"))
    jobs = doc.fetch("jobs")
    gate = jobs.fetch("commit")
    # Exactly this: another condition here, such as "TestFlight's commit is main's head", skips whole runs.
    assert_equal "github.event.workflow_run.event == 'workflow_run' && github.event.workflow_run.head_branch == 'main' && " \
                 "github.event.workflow_run.head_repository.full_name == github.repository", gate.fetch("if").strip
    assert_equal "TestFlight ${{ github.event.workflow_run.head_sha || inputs.source_sha || github.sha }}",
                 workflow("testflight.yml").fetch("run-name")
    (OPTIONAL_WORKFLOWS - ["launch-smoke.yml"]).each do |name|
      callers = jobs.select { |_, job| job["uses"] == "./.github/workflows/#{name}" }
      assert_equal 1, callers.size, "after-testflight.yml calls #{name} once"
      _, job = callers.first
      assert_equal "commit", job.fetch("needs")
      refute job.key?("if"), "#{name} always runs: Feel tested nothing on main for three days while each run found a reason to skip it"
    end
  end

  # What every daily walk needs so that one that failed, or never ran, is noticed. Returns the job that walks.
  def assert_daily_walk(name, walk_id, key)
    doc = workflow(name)
    assert_equal %w[schedule workflow_dispatch], triggers(doc).keys.sort, name
    assert_equal({ "group" => "#{File.basename(name, '.yml')}-${{ github.event_name == 'schedule' && 'schedule' || github.run_id }}",
                   "cancel-in-progress" => false }, doc.fetch("concurrency"), "#{name}: a later try never stops a walk")
    jobs = doc.fetch("jobs")
    due, walk, report = jobs.values_at("due", walk_id, "report")
    step = ->(job, command) { job.fetch("steps").find { |each| each["run"] == "ruby scripts/daily-walks.rb #{key} #{command}" } }
    assert_equal "${{ github.event_name == 'schedule' }}", step.(due, "due")&.fetch("if"), "#{name}: due asks about its own walk"
    assert_equal "write", due.dig("permissions", "actions"), "#{name}: due cancels its run"
    assert_equal "due", walk.fetch("needs"), name
    refute walk.key?("if"), "#{name}: a skipped walk shows as a pass"
    # Any condition on the jobs before it would leave a walk that failed or got no Mac, or a broken `due`, unreported.
    assert_equal "${{ !cancelled() && github.ref == 'refs/heads/main' }}", report.fetch("if"), name
    assert_equal ["due", walk_id], report.fetch("needs"), "#{name}: the report waits for the walk to end"
    assert_equal "${{ needs.due.result }}", step.(report, "report")&.dig("env", "DUE"), "#{name}: the report is about its own walk"
    assert_equal({ "contents" => "read", "actions" => "write", "issues" => "write" }, report.fetch("permissions"), name)
    walk
  end

  # After TestFlight gave main one turn in 13 hours. So it has a schedule, and nothing calls it.
  def test_two_phones_runs_on_its_own_daily_schedule
    callers = Dir[File.join(WORKFLOWS, "*.yml")].select { |path| File.read(path).include?("uses: ./.github/workflows/two-phones.yml") }
    assert_empty callers
    walk = assert_daily_walk("two-phones.yml", "two-phones", "two-phones")
    assert_equal({ "group" => "spoonjoy-macos-lane-c3", "queue" => "max" }, walk.fetch("concurrency"))
    assert_equal walk.fetch("name"), DailyWalks::WALKS.fetch("two-phones").job
  end

  def test_the_self_hosted_server_walk_runs_on_its_own_daily_schedule
    walk = assert_daily_walk("self-hosted-daily.yml", "self-hosted-server", "self-hosted")
    assert_equal "./.github/workflows/self-hosted-server.yml", walk.fetch("uses")
    journey = workflow("self-hosted-server.yml").fetch("jobs").fetch("self-hosted-journey").fetch("name")
    assert_equal "#{walk.fetch('name')} / #{journey}", DailyWalks::WALKS.fetch("self-hosted").job
    times = %w[two-phones.yml self-hosted-daily.yml].flat_map { |name| triggers(workflow(name)).fetch("schedule").map { |try| try.fetch("cron") } }
    assert_equal times.uniq, times, "the two walks share one lane, so they don't start together"
  end

  # Runs the gate's script with a fake gh that answers with the given earlier runs of this commit, and returns
  # whether the script let the checks go on, and whether it cancelled its own run. The TestFlight run that started it
  # ended as `testflight`, and `testflights` are the statuses of TestFlight's runs.
  def gate(earlier, testflight: "success", testflights: [])
    script = workflow("after-testflight.yml").dig("jobs", "commit", "steps", 0, "run")
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "runs.json"), JSON.generate("workflow_runs" => earlier))
      File.write(File.join(dir, "testflight.json"),
                 JSON.generate("workflow_runs" => testflights.map { |status| { "status" => status, "html_url" => "https://example.com/t" } }))
      File.write(File.join(dir, "gh"), <<~SH)
        #!/bin/bash
        if [[ "$1" == api ]]; then
          [[ "$2" == *"/testflight.yml/runs?event=workflow_run&"* ]] && exec jq -r "$4" "#{dir}/testflight.json"
          [[ "$2" == *"head_sha=abc&status=success&"* ]] || exit 1
          exec jq -r "$4" "#{dir}/runs.json"
        fi
        echo "$*" > "#{dir}/cancelled"
      SH
      File.write(File.join(dir, "sleep"), "#!/bin/bash\n")
      %w[gh sleep].each { |name| File.chmod(0o755, File.join(dir, name)) }
      env = { "PATH" => "#{dir}:#{ENV.fetch('PATH')}", "GH_REPO" => "o/r", "GITHUB_SHA" => "abc", "GITHUB_RUN_ID" => "9",
              "TESTFLIGHT" => testflight }
      _, status = Open3.capture2e(env, "bash", "-c", script)
      cancelled = File.join(dir, "cancelled")
      [status.success?, File.exist?(cancelled) ? File.read(cancelled).strip : nil]
    end
  end

  def test_main_cancels_a_run_for_a_commit_that_already_passed
    run = ->(id) { { "id" => id, "html_url" => "https://example.com/#{id}" } }
    assert_equal [true, nil], gate([])
    assert_equal [true, nil], gate([run.(9)]), "its own earlier attempt"
    assert_equal [false, "run cancel 9"], gate([run.(8)])
  end

  # A red Native's TestFlight run publishes nothing and ends at once, even while a build is waiting for its Macs (#739).
  def test_a_skipped_testflight_run_starts_no_optional_checks_beside_a_build
    assert_equal [false, "run cancel 9"], gate([], testflight: "skipped", testflights: %w[completed queued])
    assert_equal [true, nil], gate([], testflight: "skipped", testflights: %w[completed]), "a red Native still gets its checks"
    assert_equal [true, nil], gate([], testflight: "success", testflights: %w[completed queued]), "else a busy day would never test main"
  end

  # Every run able to publish shares one line. The release gate skips the rest, which would cancel the build waiting in it.
  def test_only_testflight_runs_that_publish_nothing_leave_its_line
    assert_equal({ "group" => "spoonjoy-testflight-internal${{ github.event_name == 'workflow_run' && " \
                              "github.event.workflow_run.conclusion != 'success' && " \
                              "format('-nothing-to-publish-{0}', github.run_id) || '' }}",
                   "cancel-in-progress" => false }, workflow("testflight.yml").fetch("concurrency"))
    gate = workflow("testflight.yml").fetch("jobs").fetch("release-gate").fetch("if").split.join(" ")
    assert_includes gate, "(github.event_name == 'workflow_dispatch' || (github.event.workflow_run.conclusion == 'success' &&"
  end

  # The phones take hours and TestFlight runs one at a time, so inside it they held up the next build, and a red phone
  # would stop a publish job that never got a Mac from being retried. One phone, a Duo folded shut, does come first: no
  # iPhone build goes out until it passed on the commit being sent.
  def test_each_builds_phone_checks_run_after_testflight_on_one_mac
    phones = ->(name) { workflow(name).fetch("jobs").values.select { |job| job["uses"].to_s.include?("/feel-phones.yml@") } }
    first = phones.("testflight.yml")
    assert_equal ['["iPhone Duo"]'], first.map { |job| job.fetch("with").fetch("phones") }
    assert_equal "${{ needs.release-gate.outputs.source_sha }}", first[0].fetch("with").fetch("app-ref")
    refute first[0].key?("concurrency"), "a build must not wait behind lane c's optional runs"
    assert_includes workflow("testflight.yml").dig("jobs", "feel-passed", "needs"), "feel"
    job = phones.("feel-each-build.yml").fetch(0)
    assert_equal({ "group" => "spoonjoy-phones-each-build" }, job.fetch("concurrency"), "a newer build replaces one still waiting")
    assert_equal 1, job.fetch("with").fetch("at-once")

    # The names its first job looks for in the TestFlight run.
    publish = workflow("testflight.yml").fetch("jobs").fetch("publish-internal")
    script = workflow("feel-each-build.yml").dig("jobs", "build", "steps", 0, "run")
    step = publish.fetch("steps").find { |s| s["run"].to_s.include?("ci-publish-testflight.sh") }
    [publish.fetch("name"), step.fetch("name")].each { |name| assert_includes script, %(.name == "#{name}") }
  end

  # Its first two runs found no published build, skipped the phones and showed as a pass (51689211561, 51694093915).
  # A retried TestFlight run finishes again, so a build that a run already has is not tested twice.
  def test_a_builds_phone_checks_cancel_themselves_when_there_is_no_new_build
    script = workflow("feel-each-build.yml").dig("jobs", "build", "steps", 0, "run")
    refute workflow("feel-each-build.yml").dig("jobs", "feel").key?("if"), "a skipped Feel job shows as a pass"
    find = lambda do |conclusion, others = [], earlier_jobs = []|
      steps = [{ "name" => "Publish exact candidate to Spoonjoy Internal", "conclusion" => conclusion }]
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "jobs.json"), JSON.generate("jobs" => [{ "name" => "Publish internal TestFlight", "steps" => steps }]))
        File.write(File.join(dir, "earlier.json"), JSON.generate("jobs" => earlier_jobs.map { |name, result| { "name" => name, "conclusion" => result } }))
        runs = [{ "id" => 9, "conclusion" => nil }, *others].map { |run| { "display_title" => "Feel of TestFlight #{'a' * 40}", "html_url" => "u" }.merge(run) }
        File.write(File.join(dir, "runs.json"), JSON.generate("workflow_runs" => runs))
        File.write(File.join(dir, "gh"), <<~SH)
          #!/bin/bash
          [[ "$1" == api && "$2" == */feel-each-build.yml/runs* ]] && exec jq -r "$4" "#{dir}/runs.json"
          [[ "$1" == api && "$2" == */runs/7/* ]] && exec jq -r "$4" "#{dir}/earlier.json"
          [[ "$1" == api ]] && exec jq -r "$4" "#{dir}/jobs.json"
          echo "$*" > "#{dir}/cancelled"
        SH
        File.write(File.join(dir, "sleep"), "#!/bin/bash\n")
        %w[gh sleep].each { |name| File.chmod(0o755, File.join(dir, name)) }
        env = { "PATH" => "#{dir}:#{ENV.fetch('PATH')}", "GITHUB_REPOSITORY" => "o/r", "GITHUB_RUN_ID" => "9", "RUN_ID" => "8",
                "TITLE" => "TestFlight #{'a' * 40}", "GITHUB_OUTPUT" => File.join(dir, "out") }
        _, status = Open3.capture2e(env, "bash", "-c", script)
        read = ->(name) { File.exist?(File.join(dir, name)) ? File.read(File.join(dir, name)).strip : nil }
        [status.success?, read.("cancelled"), read.("out")]
      end
    end
    assert_equal [true, nil, "sha=#{'a' * 40}"], find.("success")
    untested = [false, "run cancel 9 --repo o/r", nil]
    assert_equal untested, find.("skipped")
    [nil, "success", "failure"].each { |earlier| assert_equal untested, find.("success", [{ "id" => 7, "conclusion" => earlier }]) }
    cancelled = [{ "id" => 7, "conclusion" => "cancelled" }]
    build, phone, other, pages = "Feel / Build Spoonjoy for the phones", "Feel / Spoonjoy on iPhone 17 at a", "Feel / Spoonjoy on iPhone Air at a", "Pages / Spoonjoy pages from iPhone 17 at a"
    assert find.("success", cancelled).first, "that run tested nothing"
    assert find.("success", cancelled, [[build, "success"], [phone, "cancelled"], [pages, "success"]]).first, "no phone tested it"
    assert find.("success", cancelled, [[build, "success"], [phone, "success"], [other, "cancelled"]]).first, "a phone is missing"
    assert_equal untested, find.("success", cancelled, [[build, "success"], [phone, "success"], [other, "failure"], [pages, "cancelled"]]), "it lost only its pages"
    assert find.("success", [{ "id" => 7, "display_title" => "Feel of TestFlight #{'b' * 40}", "conclusion" => "success" }]).first, "another build"
  end

  # A build goes on to the App Store only when its own commit passed Launch smoke, so TestFlight runs it for the
  # commit it publishes, beside the publish jobs. After TestFlight ran it hours later and only for main's head.
  def test_testflight_runs_launch_smoke_for_the_commit_it_publishes
    jobs = workflow("testflight.yml").fetch("jobs")
    smoke = jobs.fetch("launch-smoke")
    assert_equal "./.github/workflows/launch-smoke.yml", smoke.fetch("uses")
    assert_equal "release-gate", smoke.fetch("needs")
    assert_equal "${{ needs.release-gate.outputs.source_sha }}", smoke.fetch("with").fetch("ref")
    refute(workflow("after-testflight.yml").fetch("jobs").any? { |_, job| job["uses"].to_s.end_with?("launch-smoke.yml") })

    called = workflow("launch-smoke.yml")
    assert_equal "string", triggers(called).fetch("workflow_call").fetch("inputs").fetch("ref").fetch("type")
    assert_equal 1, called.fetch("jobs").size, "each job more is one more Mac GitHub may never place"
    job = called.fetch("jobs").values.first
    assert_equal "${{ inputs.ref }}", job.fetch("steps").first.fetch("with").fetch("ref"), "it checks out the named commit"
    assert_match(/\A\$\{\{ inputs\.ref && format\(.* \|\| format\('spoonjoy-macos-lane-by-hand-.* \}\}\z/, job.fetch("concurrency").fetch("group"),
                 "TestFlight names a commit, so its run waits in no lane, even when TestFlight was started by hand")
  end

  # The record is what the App Store workflow sends from, so it needs both platforms' numbers and Launch smoke's answer.
  def test_testflight_records_a_build_only_with_its_launch_smoke_result
    record = workflow("testflight.yml").fetch("jobs").fetch("record-builds")
    assert_equal %w[launch-smoke publish-internal publish-mac-app-store release-gate], record.fetch("needs").sort
    assert_equal({ "contents" => "read", "deployments" => "write" }, record.fetch("permissions"))
    env = record.fetch("steps").last.fetch("env")
    assert_equal "${{ needs.launch-smoke.result }}", env.fetch("LAUNCH_SMOKE")
    assert_equal "${{ needs.publish-internal.outputs.build }}", env.fetch("IOS_BUILD")
    assert_equal "${{ needs.publish-mac-app-store.outputs.build }}", env.fetch("MAC_BUILD")
  end

  def test_closing_a_pull_request_stops_only_its_own_pull_request_runs
    doc = workflow("pr-closed.yml")
    assert_equal({ "pull_request" => { "types" => ["closed"] } }, triggers(doc))
    script = doc.fetch("jobs").fetch("stop-checks").fetch("steps").map { |step| step["run"].to_s }.join("\n")
    assert_includes script, "actions/workflows/native.yml/runs?event=pull_request&head_sha=$HEAD_SHA"
    assert_includes script, 'select(.status != \\"completed\\")'
    # GitHub empties a run's pull_requests once the pull request merges, so the head branch scopes the cancel.
    refute_includes script, ".pull_requests", "a merged pull request's runs list no pull requests"
    assert_includes script, "select(.head_branch == $HEAD_REF)"
    assert_includes script, "select(.head_repository.full_name == $REPO_JSON)"
  end

  def test_testflight_still_waits_only_for_native_on_main
    on = triggers(workflow("testflight.yml"))
    assert_equal({ "workflows" => ["Native"], "types" => ["completed"], "branches" => ["main"] }, on.fetch("workflow_run"))
  end
end
