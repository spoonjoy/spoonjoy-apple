# frozen_string_literal: true

# Run: ruby scripts/test/optional_checks_wait_test.rb
#
# The account has only a few macOS runners. On a pull request, optional macOS work (Journeys, Launch smoke, Feel,
# Beta SDK, the App Intents X-ray) starts only after every required check has passed, so a required job never queues
# behind it. These tests hold the workflows to that shape.
require "fileutils"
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
    "reins-journeys" => "Reins journeys",
    "native-scenario-verifier" => "Native scenario verifier",
    "app-bundle" => "App bundle"
  }.freeze
  OPTIONAL_WORKFLOWS = %w[journeys.yml launch-smoke.yml feel.yml beta-sdk.yml].freeze

  def workflow(name)
    YAML.safe_load(File.read(File.join(WORKFLOWS, name)))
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

  def test_only_native_starts_macos_work_on_a_pull_request
    Dir[File.join(WORKFLOWS, "*.yml")].sort.each do |path|
      name = File.basename(path)
      next if name == "native.yml"

      doc = YAML.safe_load(File.read(path))
      next unless runs_on_macos?(doc)

      fix = "#{name} runs on macOS: drop its pull_request trigger, add workflow_call, and call it from native.yml after the required checks"
      events = triggers(doc).keys
      refute_includes events, "pull_request", fix
      refute_includes events, "pull_request_target", fix
    end
  end

  def test_native_calls_each_optional_workflow_after_every_required_check
    OPTIONAL_WORKFLOWS.each do |name|
      callers = native_jobs.select { |_, job| job["uses"] == "./.github/workflows/#{name}" }
      assert_equal 1, callers.size, "Native calls #{name} once"
      id, job = callers.first
      refute job.key?("secrets"), "#{id} needs no secrets; pull requests from forks must not get them"
    end
  end

  MAIN_OPTIONAL_WORKFLOWS = (OPTIONAL_WORKFLOWS + %w[app-intents-xray.yml]).freeze

  def test_optional_workflows_are_callable_and_never_start_on_their_own_for_main
    MAIN_OPTIONAL_WORKFLOWS.each do |name|
      on = triggers(workflow(name))
      assert on.key?("workflow_call"), "#{name} must be callable"
      refute on.key?("push"), "#{name} runs on main from after-testflight.yml, not beside Native and TestFlight"
      refute on.key?("schedule"), name
    end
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
    (MAIN_OPTIONAL_WORKFLOWS - ["launch-smoke.yml"]).each do |name|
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

  # A pull request's optional checks stop when it merges, so a walk of about 30 minutes would almost never finish there,
  # and After TestFlight gave main one turn in 13 hours. So it has a schedule, and nothing calls it.
  def test_two_phones_runs_on_its_own_daily_schedule
    callers = Dir[File.join(WORKFLOWS, "*.yml")].select { |path| File.read(path).include?("uses: ./.github/workflows/two-phones.yml") }
    assert_empty callers
    walk = assert_daily_walk("two-phones.yml", "two-phones", "two-phones")
    assert_equal({ "group" => "spoonjoy-macos-lane-c3", "queue" => "max" }, walk.fetch("concurrency"))
    assert_equal walk.fetch("name"), DailyWalks::WALKS.fetch("two-phones").job
  end

  # Merging stops a pull request's run of this too: it finished 4 times in about 100 (#536).
  def test_the_self_hosted_server_walk_runs_on_its_own_daily_schedule
    walk = assert_daily_walk("self-hosted-daily.yml", "self-hosted-server", "self-hosted")
    assert_equal "./.github/workflows/self-hosted-server.yml", walk.fetch("uses")
    journey = workflow("self-hosted-server.yml").fetch("jobs").fetch("self-hosted-journey").fetch("name")
    assert_equal "#{walk.fetch('name')} / #{journey}", DailyWalks::WALKS.fetch("self-hosted").job
    times = %w[two-phones.yml self-hosted-daily.yml].flat_map { |name| triggers(workflow(name)).fetch("schedule").map { |try| try.fetch("cron") } }
    assert_equal times.uniq, times, "the two walks share one lane, so they don't start together"
  end

  # Runs the gate's script with a fake gh that answers with the given earlier runs of this commit, and returns
  # whether the script let the checks go on, and whether it cancelled its own run.
  def gate(earlier)
    script = workflow("after-testflight.yml").dig("jobs", "commit", "steps", 0, "run")
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "runs.json"), JSON.generate("workflow_runs" => earlier))
      File.write(File.join(dir, "gh"), <<~SH)
        #!/bin/bash
        if [[ "$1" == api ]]; then
          [[ "$2" == *"head_sha=abc&status=success&"* ]] || exit 1
          exec jq -r "$4" "#{dir}/runs.json"
        fi
        echo "$*" > "#{dir}/cancelled"
      SH
      File.write(File.join(dir, "sleep"), "#!/bin/bash\n")
      %w[gh sleep].each { |name| File.chmod(0o755, File.join(dir, name)) }
      env = { "PATH" => "#{dir}:#{ENV.fetch('PATH')}", "GH_REPO" => "o/r", "GITHUB_SHA" => "abc", "GITHUB_RUN_ID" => "9" }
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

  # The phones take hours and TestFlight runs one at a time, so inside it they held up the next build, and a red phone
  # would stop a publish job that never got a Mac from being retried. One phone, a Duo folded shut, does come first: no
  # iPhone build goes out until it passed on the commit being sent.
  def test_each_builds_phone_checks_run_after_testflight_on_one_mac
    phones = ->(name) { workflow(name).fetch("jobs").values.select { |job| job["uses"].to_s.include?("/feel-phones.yml@") } }
    first = phones.("testflight.yml")
    assert_equal ['["iPhone Duo"]'], first.map { |job| job.fetch("with").fetch("phones") }
    assert_equal "${{ needs.release-gate.outputs.source_sha }}", first[0].fetch("with").fetch("app-ref")
    refute first[0].key?("concurrency"), "a build must not wait behind lane c's optional runs"
    assert_includes workflow("testflight.yml").dig("jobs", "publish-internal", "needs"), "feel"
    job = phones.("feel-each-build.yml").fetch(0)
    assert_equal({ "group" => "spoonjoy-phones-each-build" }, job.fetch("concurrency"), "a newer build replaces one still waiting")
    assert_equal 1, job.fetch("with").fetch("at-once")
    kit = File.read(File.expand_path("../../Package.swift", __dir__))[/ouro-ui-apple\.git", revision: "(\h{40})"/, 1]
    assert_equal [kit, kit], [job.fetch("uses").split("@").last, job.fetch("with").fetch("tooling-ref")], "the kit commit Package.swift pins"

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
    find = lambda do |conclusion, others = []|
      steps = [{ "name" => "Publish exact candidate to Spoonjoy Internal", "conclusion" => conclusion }]
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "jobs.json"), JSON.generate("jobs" => [{ "name" => "Publish internal TestFlight", "steps" => steps }]))
        runs = [{ "id" => 9, "conclusion" => nil }, *others].map { |run| { "display_title" => "Feel of TestFlight #{'a' * 40}", "html_url" => "u" }.merge(run) }
        File.write(File.join(dir, "runs.json"), JSON.generate("workflow_runs" => runs))
        File.write(File.join(dir, "gh"), <<~SH)
          #!/bin/bash
          [[ "$1" == api && "$2" == */feel-each-build.yml/runs* ]] && exec jq -r "$4" "#{dir}/runs.json"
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
    assert find.("success", [{ "id" => 7, "conclusion" => "cancelled" }]).first, "that run tested nothing"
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
    assert_match(/\A\$\{\{ github\.event_name == 'pull_request' && 'spoonjoy-macos-lane-c3'\s+\|\| format\(/,
                 job.fetch("concurrency").fetch("group"), "it stays out of lane c for TestFlight")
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

  def test_nothing_on_main_is_cancelled_by_an_optional_workflow
    MAIN_OPTIONAL_WORKFLOWS.each do |name|
      concurrency = workflow(name).fetch("concurrency")
      assert_includes ["${{ github.event_name == 'pull_request' }}", false], concurrency.fetch("cancel-in-progress"), name
    end
  end

  # Every optional macOS job on a pull request, by Native's job id.
  def optional_jobs
    native_jobs.select { |_, job| job["uses"] || Array(job["needs"]).include?("app-paths") }
  end

  def test_every_optional_job_waits_for_the_required_checks_and_a_change_to_the_app
    assert_equal %w[app-intents-xray beta-sdk browser-sign-in-simulator feel journeys launch-smoke self-hosted-server], optional_jobs.keys.sort
    optional_jobs.each do |id, job|
      assert_equal "needs.app-paths.outputs.changed == 'true'", job.fetch("if"), id
      assert_equal (REQUIRED_JOBS.keys + ["app-paths"]).sort, job.fetch("needs").sort, id
    end
    # Skipped off pull requests, and a job that needs a skipped job is skipped too.
    assert_equal "github.event_name == 'pull_request'", native_jobs.fetch("app-paths").fetch("if")
  end

  # Runs the job's own script on a merge commit whose pull request changed these files, after main moved on.
  def app_changed?(*files)
    job = native_jobs.fetch("app-paths")
    step = job.fetch("steps").find { |candidate| candidate["id"] == "paths" }
    assert_equal({ "changed" => "${{ steps.paths.outputs.changed }}" }, job.fetch("outputs"))
    Dir.mktmpdir do |dir|
      git = ->(*args) { assert system("git", "-C", dir, "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "maintenance.auto=false", *args, out: File::NULL, err: File::NULL), args.join(" ") }
      write = lambda do |*paths|
        paths.each { |path| FileUtils.mkdir_p(File.dirname(File.join(dir, path))) && File.write(File.join(dir, path), "x") }
        git.("add", "-A")
        git.("commit", "-m", "change")
      end
      git.("init", "-b", "main")
      write.("start")
      git.("checkout", "-b", "change")
      write.(*files)
      git.("checkout", "main")
      write.("Apps/already-on-main.swift")
      git.("merge", "--no-ff", "--no-edit", "change")
      output = File.join(dir, ".git/output")
      out, status = Open3.capture2e({ "GITHUB_OUTPUT" => output, "GITHUB_STEP_SUMMARY" => File::NULL }, "bash", "-c", step.fetch("run"), chdir: dir)
      assert status.success?, out
      File.read(output)[/^changed=(true|false)$/, 1] == "true"
    end
  end

  # #592: these filled lane c with 33 jobs on 2026-12-23, and GitHub failed the next pull request's.
  def test_a_change_the_app_is_not_built_from_starts_no_optional_job
    refute app_changed?(".github/workflows/rerun-unplaced-mac-jobs.yml", "scripts/rerun-unplaced-mac-jobs.rb", "scripts/test/rerun_unplaced_mac_jobs_test.rb")
    refute app_changed?("docs/apple-distribution.md", "README.md", "Tests/SpoonjoyCoreTests/RecipeTests.swift", "changes/a-tale.md")
    project = File.read(File.join(ROOT, "Spoonjoy.xcodeproj/project.pbxproj"))
    Dir.children(File.join(ROOT, "Sources")).each do |target|
      assert_equal project.include?(target), app_changed?("Sources/#{target}/Nodes/Node.swift"), "Sources/#{target}"
    end
    # The project file would not name a target of ours that SpoonjoyCore itself started to use.
    core = File.read(File.join(ROOT, "Package.swift"))[/\.target\(\s*name: "SpoonjoyCore",\s*dependencies: \[(.*?)\],/m, 1]
    assert_empty core.gsub(/\.product\([^)]*\)/, "").scan(/"[^"]+"/), "App paths must list what SpoonjoyCore is built from"
  end

  def test_a_change_to_the_app_or_to_an_optional_check_starts_them_all
    ["Apps/Spoonjoy/Shared/App.swift", "Apps/Spoonjoy/Crème.swift", "Sources/SpoonjoyCore/Recipe.swift", "actions/generated/OuroActions.swift", "Package.swift", "scripts/capture-native-screenshots.sh",
     "Spoonjoy.xcodeproj/project.pbxproj", "Tests/SpoonjoyBrowserSignInTests/SignInTests.swift"].each do |path|
      assert app_changed?("docs/readme.md", path, "scripts/changelog.rb"), path
    end
    used = optional_jobs.flat_map do |_, job|
      job["uses"] ? [job["uses"].delete_prefix("./"), File.read(File.join(ROOT, job["uses"]))] : [job.to_s]
    end.join("\n").scan(%r{(?:\.github/(?:actions|scripts|workflows)|scripts|config)/[\w./-]*\w}).uniq
    used += used.grep(/\.rb\z/).flat_map { |path| File.read(File.join(ROOT, path)).scan(/^require_relative "(.+)"/).map { |lib,| "scripts/#{lib}.rb" } }
    assert_includes used, "scripts/lib/xray_expectations.rb"
    used.select { |path| File.exist?(File.join(ROOT, path)) }.each { |path| assert app_changed?(File.directory?(File.join(ROOT, path)) ? "#{path}/action.yml" : path), "an optional check uses #{path}" }
  end

  # With auto-merge, the required checks passing is also the merge, and main's push runs the optional checks again.
  def test_closing_a_pull_request_stops_only_its_own_pull_request_runs
    doc = workflow("pr-closed.yml")
    assert_equal({ "pull_request" => { "types" => ["closed"] } }, triggers(doc))
    script = doc.fetch("jobs").fetch("stop-optional-checks").fetch("steps").map { |step| step["run"].to_s }.join("\n")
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
