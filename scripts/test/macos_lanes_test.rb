# frozen_string_literal: true

# Run: ruby scripts/test/macos_lanes_test.rb
#
# spoonjoy runs at most 5 macOS jobs at once (GitHub Free), xcode-27 included. Optional work waits in lane c, one job at
# a time (see the note at the top of native.yml), and the required checks wait in no lane. A run started by hand waits
# in one of three lanes of its own, so it isn't behind hours of main's (#926). These tests fail an optional macOS job
# with no lane, as a new Siri journey job was on 2026-11-11, including in every reusable workflow that a workflow_run
# workflow calls, and a required one that waits for anything but a runner. The phone checks of each published build
# (feel-each-build.yml) have a lane of their own; optional_checks_wait_test.rb checks it.
require "minitest/autorun"
require "yaml"

class MacosLanesTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  WORKFLOWS = File.join(ROOT, ".github/workflows")
  # Lane c's group is spoonjoy-macos-lane-c3. GitHub left spoonjoy-macos-lane-c held by a holder lost in the
  # 2026-11-12 outage (#309), and spoonjoy-macos-lane-c2 the same way on 2026-11-24, so no job in either starts again.
  LANE = /spoonjoy-macos-lane-(c)3\b/
  # A commit's hash is evenly spread, so a third of the commits go to each lane.
  BY_HAND_LANE = "format('spoonjoy-macos-lane-by-hand-{0}', " \
                 "github.sha < '55' && 1 || github.sha < 'aa' && 2 || 3)"
  BY_HAND = "github.event_name == 'workflow_dispatch' && #{BY_HAND_LANE} || "
  STUCK_GROUPS = ["spoonjoy-macos-lane-c'", "spoonjoy-macos-lane-c2"].freeze
  # Tied to shipping, so never laned: they share the slots outside the lanes with the merge queue and main.
  UNLANED = %w[testflight.yml testflight-signing-dry-run.yml review-demo-launch.yml].freeze
  REQUIRED = %w[app-bundle swift-tests].freeze

  def workflow(name)
    YAML.safe_load(File.read(File.join(WORKFLOWS, name)), aliases: true)
  end

  # YAML 1.1 reads the bare key `on` as true.
  def triggers(doc)
    on = doc.key?(true) ? doc[true] : doc.fetch("on")
    on.is_a?(Hash) ? on.keys : Array(on)
  end

  # Broad on purpose: runs-on as a label, an array, a group hash, an expression or a matrix value. A false
  # positive only asks for a lane.
  def macos?(job)
    [job["runs-on"], job.dig("strategy", "matrix")].to_s.match?(/macos|xcode-/i)
  end

  def macos_jobs(name)
    workflow(name).fetch("jobs").select { |_, job| macos?(job) }
  end

  def lane_of(job)
    concurrency = job["concurrency"]
    return nil unless concurrency.is_a?(Hash) && concurrency["queue"] == "max"

    group = concurrency["group"].to_s
    group[LANE, 1] || ("by hand" if group.include?(BY_HAND_LANE) || group == "spoonjoy-macos-lane-by-hand-1")
  end

  def called_workflows(name)
    workflow(name).fetch("jobs").values.map do |job|
      job["uses"].to_s[%r{\A\./\.github/workflows/(.+\.ya?ml)\z}, 1]
    end.compact
  end

  def all_workflows
    Dir[File.join(WORKFLOWS, "*.{yml,yaml}")].map { |path| File.basename(path) }.sort
  end

  def test_every_macos_job_waits_in_a_lane
    all_workflows.each do |name|
      next if UNLANED.include?(name)

      macos_jobs(name).each do |id, job|
        next if name == "native.yml" && REQUIRED.include?(id)

        refute_nil lane_of(job), "#{name} job #{id} runs on macOS with no lane: give it concurrency " \
                                 "group 'spoonjoy-macos-lane-c3' and queue: max"
        refute job["concurrency"].key?("cancel-in-progress"), "#{name} job #{id}: a lane never cancels"
      end
    end
  end

  def test_an_optional_check_started_by_hand_waits_only_behind_others_like_it
    [*called_workflows("after-testflight.yml"), "self-hosted-server.yml"].each do |name|
      macos_jobs(name).each { |id, job| assert_includes job.dig("concurrency", "group"), BY_HAND, "#{name} job #{id}" }
    end
  end

  def test_no_workflow_uses_a_stuck_lane_c_group
    all_workflows.each do |name|
      text = File.read(File.join(WORKFLOWS, name))
      STUCK_GROUPS.each do |group|
        refute_includes text, group,
                        "#{name} uses #{group.delete("'")}, which GitHub never releases (#309); use spoonjoy-macos-lane-c3"
      end
    end
  end

  def test_no_laned_workflow_calls_an_unlaned_one
    (all_workflows - UNLANED).each do |caller|
      called_workflows(caller).each do |name|
        refute_includes UNLANED, name, "#{caller} calls #{name}, so its jobs would run with no lane"
      end
    end
  end

  def test_reusable_workflows_called_by_workflow_run_are_laned
    callers = (all_workflows - UNLANED).select { |name| triggers(workflow(name)).include?("workflow_run") }
    refute_empty callers, "after-testflight.yml runs on workflow_run"
    callers.each do |caller|
      called_workflows(caller).each do |name|
        macos_jobs(name).each do |id, job|
          assert_equal "c", lane_of(job), "#{caller} calls #{name}; its job #{id} is optional work for lane c"
        end
      end
    end
  end

  # Each job used to skip its steps once main had moved on (#413), and a skipped job shows as passed: on main, Feel tested
  # nothing for three days. So no job in After TestFlight may leave its work undone because of which commit is newest.
  # A step may ask only how earlier steps went, or what the caller asked for.
  STEP_CONDITION = /(always|failure|cancelled)\(\)|steps\.[\w-]+\.outcome|steps\.attempt1\.outputs\.class|inputs\.ax5/

  # The daily walks run on main by their own schedules, under the same rules.
  def test_mains_optional_jobs_always_do_their_work
    [*called_workflows("after-testflight.yml"), *called_workflows("self-hosted-daily.yml"), "two-phones.yml"].each do |name|
      macos_jobs(name).each do |id, job|
        job.fetch("steps").each do |step|
          rest = step["if"].to_s.gsub(STEP_CONDITION, "").gsub(/'[^']*'/, "")
          refute_match(/\b(env|github|vars|needs|steps|inputs|hashFiles)\b/, rest,
                       "#{name} job #{id} step #{step['name'] || step['uses']}: this could skip the check and still pass")
        end
      end
    end
  end

  # Beside a newly booted phone, four of Feel's builds hit their 35-minute limit (#596). With a new phone's
  # first-day jobs running, five checks in a row ran out of time without starting a test (#843).
  def test_feel_builds_before_its_phone_starts_and_starts_every_simulator_quiet
    steps = workflow("feel.yml").fetch("jobs").fetch("feel").fetch("steps")
    build = steps.index { |step| step["run"].to_s.include?("xcodebuild build-for-testing") }
    phone = steps.index { |step| step["run"].to_s.include?("start-quiet-simulator.sh") }
    test = steps.index { |step| step["run"].to_s.include?("scripts/check-feel.sh") }
    assert_equal [build, phone, test].uniq.sort, [build, phone, test], "feel.yml: build, start the phone, test"
    steps.each { |step| refute_match(/create-and-boot-simulator|ci-simulator|simctl boot/, step["run"].to_s, "feel.yml: #{step["name"]}") }
    # The start script puts UDID in the job's environment. A step that set its own got an empty one, and never ran its check.
    steps.each { |step| refute_includes step.fetch("env", {}).keys, "UDID", "feel.yml: #{step["name"]}" }
    starts = File.readlines(File.join(ROOT, ".github/scripts/start-quiet-simulator.sh")).grep(/"\$simulator" (start|wait)/)
    assert_equal 2, starts.length
    starts.each { |line| assert_includes line, "--no-first-boot-jobs" }
    assert_includes steps[build]["run"], "ARCHS=arm64", "feel.yml: a generic destination also builds x86_64 without it"
  end

  # A run that wrote secrets must never leave them on the runner. Cleanup only deletes files under $RUNNER_TEMP.
  CREDENTIAL_CLEANUP = "Remove credentials"

  def test_credential_cleanup_on_main_always_runs_and_only_deletes
    cleanups = 0
    called = all_workflows.select { |name| triggers(workflow(name)).include?("workflow_run") }.map { |caller| called_workflows(caller) }
    [*called, called_workflows("self-hosted-daily.yml"), ["two-phones.yml"]].each do |names|
      names.each do |name|
        macos_jobs(name).each do |id, job|
          job.fetch("steps").select { |step| step["name"] == CREDENTIAL_CLEANUP }.each do |step|
            cleanups += 1
            assert_includes step["if"].to_s, "always()", "#{name} job #{id}: #{CREDENTIAL_CLEANUP} runs whatever happened"
            step.fetch("run").to_s.each_line.map(&:strip).reject(&:empty?).each do |line|
              assert_match %r{\Arm -(rf|f) "\$RUNNER_TEMP/[^"]+"\z}, line,
                           "#{name} job #{id}: #{CREDENTIAL_CLEANUP} only deletes files under $RUNNER_TEMP"
            end
          end
        end
      end
    end
    assert_operator cleanups, :>, 0, "some job on main removes credentials"
  end

  # GitHub often never places an arm64 macOS job for this org (#333), so only a job that needs Xcode 27 asks for one.
  def test_required_checks_wait_only_for_a_runner_and_leave_arm64_to_app_bundle
    REQUIRED.each do |id|
      job = workflow("native.yml").fetch("jobs").fetch(id)
      refute job.key?("concurrency"), "native.yml job #{id}: a required check waits in no lane"
      refute_match(/macos-26(?!-intel)|xcode/, job["runs-on"], "native.yml job #{id}") unless id == "app-bundle"
    end
  end
end
