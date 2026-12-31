# frozen_string_literal: true

# Run: ruby scripts/test/verify_testflight_release_candidate_test.rb
require "minitest/autorun"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "yaml"
require_relative "../verify-testflight-release-candidate"

class VerifyTestFlightReleaseCandidateTest < Minitest::Test
  SOURCE = "a" * 40
  MAIN = "b" * 40

  Evidence = Struct.new(:ancestor, :overtaken?) do
    def checked_out_sha
      VerifyTestFlightReleaseCandidateTest::SOURCE
    end

    def main_ref
      { "object" => { "sha" => VerifyTestFlightReleaseCandidateTest::MAIN } }
    end

    def main_ancestor?(_source, _main)
      ancestor
    end
  end

  def verify(dir, superseded_ok:, ancestor: true, allow_rollback: false)
    TestFlightReleaseCandidateVerifier.new(
      source_sha: SOURCE, repository: "spoonjoy/spoonjoy-apple", platform: "ios", allow_rollback: allow_rollback,
      rollback_reason: allow_rollback ? "test" : "", rollback_notes: "", output_dir: dir,
      evidence: Evidence.new(ancestor, true), superseded_ok: superseded_ok, github_output: File.join(dir, "out")
    ).verify
  end

  def test_a_rerun_skips_when_a_newer_run_has_overtaken_it
    Dir.mktmpdir do |dir|
      assert verify(dir, superseded_ok: true)["superseded"]
      assert_includes File.read(File.join(dir, "out")), "superseded=true"
      assert File.exist?(File.join(dir, "testflight-release-candidate-superseded.json"))
    end
  end

  def test_manual_run_still_needs_an_explicit_rollback
    Dir.mktmpdir do |dir|
      error = assert_raises(CandidateVerificationError) { verify(dir, superseded_ok: false) }
      assert_match(/not current main/, error.message)
    end
  end

  def test_a_commit_off_main_is_never_superseded
    Dir.mktmpdir do |dir|
      error = assert_raises(CandidateVerificationError) { verify(dir, superseded_ok: true, ancestor: false) }
      assert_match(/not an ancestor of main/, error.message)
    end
  end

  # main is the only thing that ships: a fix for a version with App Review merges to main like any other.
  def test_only_main_commits_are_candidates
    refute_includes TestFlightReleaseCandidateVerifier.instance_method(:initialize).parameters.map(&:last), :release_branch
    refute_match(/release.branch/i, File.read(File.expand_path("../verify-testflight-release-candidate.rb", __dir__)))
  end

  # Runs each verify step of testflight.yml, word for word, against recorded evidence: the options it passes must be the
  # ones the script takes, or every automatic publish fails.
  def verify_steps
    workflow = YAML.safe_load(File.read(File.expand_path("../../.github/workflows/testflight.yml", __dir__)), aliases: true)
    steps = workflow.fetch("jobs").values.flat_map { |job| job["steps"] || [] }
    steps.select { |step| step["run"].to_s.include?("verify-testflight-release-candidate.rb") }
  end

  def run_step(dir, run, conclusion: "success", main: SOURCE, env: {}, attempt: 1, queue: nil, passed_before: nil)
    time = "2026-12-24T00:00:00Z"
    { "checked-out-sha.txt" => SOURCE, "is-main-ancestor.txt" => "true",
      "main-ref.json" => { "object" => { "sha" => main } },
      "runs.json" => { "workflow_runs" => [{ "id" => 7, "run_number" => 3, "run_attempt" => attempt, "head_sha" => SOURCE,
                                              "head_branch" => "main", "event" => "push",
                                              "path" => ".github/workflows/native.yml", "status" => "completed",
                                              "conclusion" => conclusion, "created_at" => time, "updated_at" => time }] },
      "jobs.json" => { "jobs" => GreenCommit::REQUIRED_CHECKS.map do |name|
        { "name" => name, "status" => "completed", "conclusion" => "success" }
      end },
      "changelog-notes.txt" => "A tale." }
      .each { |name, content| File.write(File.join(dir, name), content.is_a?(String) ? content : JSON.generate(content)) }
    skip_mac_checks(dir, queue) if queue
    pass_before(dir, passed_before) if passed_before
    script = File.expand_path("../verify-testflight-release-candidate.rb", __dir__)
    command = run.sub("../scripts/verify-testflight-release-candidate.rb", '"$RUBY" "$SCRIPT" --fixture-dir "$FIXTURES"')
    Open3.capture2e({ "RUBY" => RbConfig.ruby, "SCRIPT" => script, "FIXTURES" => dir, "SOURCE_SHA" => SOURCE,
                      "GITHUB_REPOSITORY" => "spoonjoy/spoonjoy-apple", "GITHUB_OUTPUT" => File.join(dir, "out"),
                      "ALLOW_ROLLBACK" => "false", "SUPERSEDED_OK" => "true", "ROLLBACK_REASON" => "",
                      "ROLLBACK_NOTES" => "" }.merge(env), "bash", "-c", command, chdir: dir)
  end

  # The push run skipped its Mac checks, and the merge queue's run of the same commit ended them this way.
  def skip_mac_checks(dir, conclusion)
    runs = JSON.parse(File.read(File.join(dir, "runs.json")))
    runs["workflow_runs"] << runs["workflow_runs"].first.merge("id" => 5, "event" => "merge_group", "head_branch" => "gh-readonly-queue/main/pr-1-abc")
    jobs = JSON.parse(File.read(File.join(dir, "jobs.json")))["jobs"]
    mac = ->(job) { job["name"] != "Contracts" }
    File.write(File.join(dir, "runs.json"), JSON.generate(runs))
    { "jobs.json" => "skipped", "jobs-5.json" => conclusion }.each do |name, ended|
      File.write(File.join(dir, name), JSON.generate("jobs" => jobs.map { |job| mac.(job) ? job.merge("conclusion" => ended) : job }))
    end
  end

  # The queue passed every check on an earlier commit.
  def pass_before(dir, sha)
    runs = JSON.parse(File.read(File.join(dir, "runs.json")))
    runs["workflow_runs"] << runs["workflow_runs"].last.merge("id" => 4, "head_sha" => sha)
    File.write(File.join(dir, "runs.json"), JSON.generate(runs))
    jobs = JSON.parse(File.read(File.join(dir, "jobs.json")))["jobs"].map { |job| job.merge("conclusion" => "success") }
    File.write(File.join(dir, "jobs-4.json"), JSON.generate("jobs" => jobs))
  end

  def test_the_queues_run_stands_in_for_mac_checks_main_skipped_only_when_it_passed
    run = verify_steps.first["run"]
    { "success" => true, "cancelled" => false }.each do |queue, accepted|
      Dir.mktmpdir do |dir|
        out, status = run_step(dir, run, queue: queue)
        assert_equal accepted, status.success?, out
        assert_match(/Swift tests was not successful/, out) unless accepted
      end
    end
  end

  def test_a_commit_the_queue_skipped_ships_on_the_nearest_pass_when_only_unread_files_changed
    run = verify_steps.first["run"]
    before = "e" * 40
    { "changes/a-tale.md" => true, "Sources/SpoonjoyCore/A.swift" => false }.each do |file, accepted|
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "commit-#{SOURCE}.json"), JSON.generate("parents" => [{ "sha" => before }]))
        File.write(File.join(dir, "comparison-#{SOURCE}.json"), JSON.generate("files" => [{ "filename" => file }]))
        out, status = run_step(dir, run, queue: "skipped", passed_before: before)
        assert_equal accepted, status.success?, out
      end
    end
  end

  def test_the_workflows_own_command_accepts_green_and_refuses_red
    assert_equal 3, verify_steps.length, "one for the iPhone build, one before testers get it, one for the Mac build"
    verify_steps.each do |step|
      run = step["run"]
      used = run.scan(/\$\{?([A-Z_]+)/).flatten.uniq.grep_v(/\AGITHUB_/)
      assert_empty used - step["env"].keys, "the step must set every variable its command reads"
      Dir.mktmpdir do |dir|
        out, status = run_step(dir, run)
        assert status.success?, out
        assert_match(/^native_run_id=7$/, File.read(File.join(dir, "out")))
      end
      Dir.mktmpdir do |dir|
        out, status = run_step(dir, run, conclusion: "failure")
        refute status.success?, out
        assert_match(/was not successful/, out)
      end
      Dir.mktmpdir do |dir|
        out, status = run_step(dir, run, main: MAIN)
        assert status.success?, out
        assert_match(/^native_run_id=7$/, File.read(File.join(dir, "out")), "main moved while it waited for a Mac (#616)")
        refute JSON.parse(File.read(File.join(dir, "artifacts/apple", step["run"][%r{ci-[a-z-]+}], "release-candidate/testflight-release-candidate.json")))["rollback"]
      end
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "overtaken"), "")
        out, status = run_step(dir, run, main: MAIN)
        assert status.success?, out
        assert_match(/^superseded=true$/, File.read(File.join(dir, "out")))
        assert_match(/^::notice title=Already answered::Skipping \h{40}: a newer TestFlight run/, out)
      end
      Dir.mktmpdir do |dir|
        out, status = run_step(dir, run, main: MAIN, env: { "ALLOW_ROLLBACK" => "true", "SUPERSEDED_OK" => "false",
                                                             "ROLLBACK_REASON" => "a bad build" })
        refute status.success?, "the changelog can't say what a rollback takes away"
        assert_match(/rollback notes are required/, out)
        out, status = run_step(dir, run, main: MAIN, env: { "ALLOW_ROLLBACK" => "true", "SUPERSEDED_OK" => "false",
                                                             "ROLLBACK_REASON" => "a bad build", "ROLLBACK_NOTES" => "Back to Tuesday's build." })
        assert status.success?, out
        assert_match(/^native_run_id=7$/, File.read(File.join(dir, "out")))
        assert_equal "Back to Tuesday's build.", sent_notes(dir)
      end
    end
  end

  # The note in the file that the step's output names for the upload.
  def sent_notes(dir)
    path = File.read(File.join(dir, "out"))[/^release_notes_path=(.+)$/, 1]
    JSON.parse(File.read(path, encoding: "UTF-8")).fetch("notes")
  end

  def test_the_upload_gets_the_changelogs_note_and_a_rollback_gets_its_own
    asked = { "ALLOW_ROLLBACK" => "true", "SUPERSEDED_OK" => "false", "ROLLBACK_REASON" => "a bad build", "ROLLBACK_NOTES" => "Back to Tuesday’s crème." }
    verify_steps.each do |step|
      Dir.mktmpdir do |dir|
        assert run_step(dir, step["run"]).last.success?
        assert_equal "A tale.", sent_notes(dir)
      end
      Dir.mktmpdir do |dir|
        out, status = run_step(dir, step["run"], main: MAIN, env: asked.merge("LC_ALL" => "C"))
        assert status.success?, out
        assert_equal "Back to Tuesday’s crème.", sent_notes(dir)
      end
      Dir.mktmpdir do |dir|
        out, status = run_step(dir, step["run"], env: asked)
        assert status.success?, out
        assert_equal "A tale.", sent_notes(dir), "main's newest commit goes back to nothing"
      end
      Dir.mktmpdir do |dir|
        out, status = run_step(dir, step["run"], env: { "ROLLBACK_NOTES" => "Not a rollback." })
        refute status.success?
        assert_match(/only valid for an explicit rollback/, out)
      end
    end
  end

  def test_each_build_asks_for_its_own_platforms_notes
    assert_equal %w[ios ios mac], verify_steps.map { |step| step["run"][/--platform (\w+)/, 1] }
    workflow = YAML.safe_load(File.read(File.expand_path("../../.github/workflows/testflight.yml", __dir__)), aliases: true)
    assert_equal "read", workflow.dig("permissions", "deployments"), "the last build is a deployment"
    workflow.fetch("jobs").slice("build-internal", "publish-internal", "publish-mac-app-store").each do |id, job|
      assert_equal "read", job.fetch("permissions").fetch("deployments"), id if job["permissions"]
      source = job.fetch("steps").find { |step| step.dig("with", "path") == "release-source" }
      assert_equal 0, source.dig("with", "fetch-depth"), "#{id} compares with the last build's commit"
    end
  end

  # Real git, and a GitHub that lists `builds`: [platform, sha, build number], newest record first.
  # live is the number of the build on the App Store, or a proc that answers with it.
  def notes_for(platform, *builds, live: nil)
    replies = builds.each_with_index.map do |(built_for, sha, build), index|
      { "task" => "testflight:build", "sha" => sha, "payload" => { "platform" => built_for, "build" => build || (900 - index) } }
    end
    runner = CommandRunner.new
    runner.define_singleton_method(:capture) do |*arguments, **options|
      next super(*arguments, **options) unless arguments.first == "gh"

      page = arguments.last[/\Apage=(\d+)\z/, 1].to_i
      CommandRunner::Result.new(stdout: JSON.generate(replies.each_slice(100).to_a.fetch(page - 1, [])), stderr: "", status: 0)
    end
    LiveCandidateEvidence.new(repository: "o/r", output_dir: Dir.tmpdir, runner: runner,
                              live_build: live.respond_to?(:call) ? live : ->(_) { live&.to_s }).changelog_notes(platform)
  end

  def commit(message, files)
    files.each do |name, front|
      path = "changes/#{name}.md"
      next File.delete(path) unless front

      FileUtils.mkdir_p("changes")
      File.write(path, "---\ntestflight: #{front.sub('|', "\n")}\n---\nA tale of #{name}.\n")
    end
    assert system("git", "add", "-A") && system("git", "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", message)
    `git rev-parse HEAD`.strip
  end

  # The merge queue lands a pull request as several commits, and only some commits become builds (#689).
  def test_what_to_test_counts_from_the_platforms_last_build
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        assert system("git", "init", "-q", "-b", "main")
        old = commit("start", "waiting" => "Waiting line…", "edited" => "First words.", "gone" => "Gone line.")
        commit("the fix, with its fragment", "fix" => "Fixed line.", "mac-only" => "Mac line.|platforms: [mac]", "edited" => "New words.")
        last = commit("its tests", "gone" => nil)

        assert_equal "New in this build:\n• New words.\n• Fixed line.\n\nNot on the App Store yet:\n• Waiting line…", notes_for("ios", ["ios", old])
        assert_equal "No change you can see in this build: its tests\n\nNot on the App Store yet:\n• New words.\n• Fixed line.\n• Waiting line…",
                     notes_for("ios", ["ios", last], ["ios", old])
        assert_match(/\ANew in this build:.*• Mac line\./m, notes_for("mac", ["ios", last], ["mac", old]), "the iPhone's builds say nothing about the Mac's")
        assert_match(/\ANo change you can see/, notes_for("ios", ["ios", old, 7], ["ios", last, 8]), "an older run was rerun, and recorded its build again")
        everything = "New in this build:\n• New words.\n• Fixed line.\n• Waiting line…"
        assert_equal everything, notes_for("ios"), "no build is recorded, so nothing can be called old"
        assert_equal everything, notes_for("ios", ["ios", "c" * 40]), "nor when the build's commit isn't in the clone"

        commit("nothing waits", "waiting" => nil, "edited" => nil, "fix" => nil)
        assert_equal "We can't tell what changed since your last build. The newest change: nothing waits", notes_for("ios")
      end
    end
  end

  # A tale for both platforms waits in changes/ until the Mac has it too, long after it is live on the iPhone (#807).
  def test_what_to_test_leaves_out_what_that_platforms_live_build_has
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        assert system("git", "init", "-q", "-b", "main")
        mac_live = commit("the Mac's live build", "old" => "Old line.")
        phone_live = commit("the iPhone's live build", "both" => "Both line.", "reworded" => "First words.")
        last = commit("the last build", "reworded" => "New words.", "later" => "Later line.")
        commit("this build", "fresh" => "Fresh line.")
        builds = [["ios", last, 12], ["mac", last, 12], ["ios", phone_live, 11], ["mac", mac_live, 10]]

        assert_equal "New in this build:\n• Fresh line.\n\nNot on the App Store yet:\n• Later line.\n• New words.", notes_for("ios", *builds, live: 11)
        assert_equal "New in this build:\n• Fresh line.\n\nNot on the App Store yet:\n• Both line.\n• Later line.\n• New words.",
                     notes_for("mac", *builds, live: 10)
        assert_equal "New in this build:\n• Fresh line.", notes_for("ios", *builds, live: 12), "nothing is left, so no heading"

        crowd = Array.new(150) { |index| ["mac", last, 400 - index] }
        assert_match(/• Later line\.\n• New words\.\z/, notes_for("ios", builds.first, *crowd, *builds.drop(1), live: 11), "the live build's record is on GitHub's second page")

        [9, ->(_) { raise SocketError, "no network" }].each do |unknown|
          said, = capture_io { assert_equal "New in this build:\n• Fresh line.", notes_for("ios", *builds, live: unknown) }
          assert_match(/\A::warning::What to Test for ios leaves out/, said)
        end
        commit("only the Mac's part of a live line changes", "both" => "Both line.|order: 10", "old" => "Old line.|platforms: [ios]")
        last = commit("the Mac gets it too", "old" => "Old line.|order: 90")
        commit("a quiet build", {})
        assert_match(/yet:\n• Fresh line\.\n• Later line\.\n• New words\.\z/, notes_for("ios", ["ios", last, 13], *builds, live: 11), "the iPhone's live build tells these lines already")
        asked = nil
        notes_for("mac", *builds, live: ->(platform) { asked = platform; "10" })
        assert_equal "MAC_OS", asked
      end
    end
  end

  # Is this job's rerun behind a newer run whose attempts ended the given upload step this way?
  def overtaken?(*conclusions, attempt: 2, number: 11, status: "completed", step: "Publish exact candidate to Spoonjoy Internal", job: "publish-internal")
    replies = { "repos/o/r/actions/workflows/testflight.yml/runs" => { "workflow_runs" => [{ "id" => 5, "run_number" => number }] },
                "repos/o/r/actions/runs/5/jobs" => { "jobs" => conclusions.map { |ended| { "steps" => [{ "name" => step, "status" => status, "conclusion" => ended }] } } } }
    runner = Object.new
    runner.define_singleton_method(:capture) do |*arguments|
      raise "jobs of every attempt" if arguments[4].end_with?("/jobs") && !arguments.include?("filter=all")

      CommandRunner::Result.new(stdout: JSON.generate(replies.fetch(arguments[4])), stderr: "", status: 0)
    end
    before = ENV.to_h
    ENV.update("GITHUB_RUN_ATTEMPT" => attempt.to_s, "GITHUB_RUN_NUMBER" => "10", "GITHUB_JOB" => job)
    LiveCandidateEvidence.new(repository: "o/r", output_dir: Dir.tmpdir, runner: runner).overtaken?
  ensure
    ENV.replace(before)
  end

  def test_only_a_rerun_behind_a_newer_upload_is_overtaken
    assert overtaken?("success", nil), "the newer run uploaded, and is being rerun itself"
    assert overtaken?("failure"), "it may have uploaded before it failed"
    refute overtaken?("success", attempt: 1), "a first attempt started as main's newest, and runs go one at a time"
    refute overtaken?, "a run replaced while it waited has no jobs"
    assert overtaken?(nil, status: "in_progress"), "its Mac died while uploading"
    refute overtaken?(nil, status: "pending"), "it never reached the upload"
    refute overtaken?("skipped", nil)
    refute overtaken?("success", number: 9)
    refute overtaken?("success", job: "publish-mac-app-store"), "only its iPhone build went out"
    assert overtaken?("success", job: "build-internal", step: "Upload exact candidate for Spoonjoy Internal"), "its build has the higher number"
    refute overtaken?("success", step: "Upload exact candidate for Spoonjoy Internal"), "testers don't have the newer build yet"
    assert overtaken?("success", job: "publish-mac-app-store", step: "Upload exact candidate to App Store Connect")
  end

  def test_the_upload_steps_exist_in_testflight_yml
    jobs = YAML.safe_load(File.read(File.expand_path("../../.github/workflows/testflight.yml", __dir__)), aliases: true).fetch("jobs")
    LiveCandidateEvidence::UPLOAD_STEPS.each { |id, step| assert_includes jobs.fetch(id).fetch("steps").map { |entry| entry["name"] }, step }
  end

  class FakeRunner
    attr_reader :calls

    def initialize(present:)
      @present = present
      @calls = []
    end

    def capture(*arguments, allowed_statuses: [0])
      @calls << arguments
      status = arguments[1] == "cat-file" && !@present ? 128 : 0
      CommandRunner::Result.new(stdout: "", stderr: "", status: status)
    end
  end

  def test_fetches_main_when_the_checkout_predates_it
    runner = FakeRunner.new(present: false)
    assert LiveCandidateEvidence.new(repository: "o/r", output_dir: Dir.tmpdir, runner: runner).main_ancestor?(SOURCE, MAIN)
    assert_includes runner.calls, ["git", "fetch", "--no-tags", "--quiet", "origin", MAIN]
  end

  def test_skips_the_fetch_when_main_is_already_present
    runner = FakeRunner.new(present: true)
    LiveCandidateEvidence.new(repository: "o/r", output_dir: Dir.tmpdir, runner: runner).main_ancestor?(SOURCE, MAIN)
    refute(runner.calls.any? { |call| call[1] == "fetch" })
  end

  # Answers each capture with the next of `answers`: a message to refuse with, or the text GitHub sends.
  class AnsweringRunner
    attr_reader :commands

    def initialize(*answers)
      @answers = answers
      @commands = []
    end

    def capture(*arguments, **)
      @commands << arguments.first(3).join(" ")
      answer = @answers.shift
      raise CandidateVerificationError, answer if answer.start_with?("command failed")

      CommandRunner::Result.new(stdout: answer, stderr: "", status: 0)
    end
  end

  def read_main(*answers)
    waited = []
    evidence = LiveCandidateEvidence.new(repository: "o/r", output_dir: Dir.tmpdir, runner: AnsweringRunner.new(*answers),
                                         sleeper: ->(seconds) { waited << seconds })
    result = nil
    capture_io do
      result = evidence.main_ref
    rescue CandidateVerificationError => error
      result = error.message
    end
    [result, waited]
  end

  OUTAGE = "command failed (gh api): gh: Server Error (HTTP 502)"

  def test_a_github_outage_is_waited_out
    assert_equal [{ "ref" => "main" }, [5, 15]], read_main(OUTAGE, OUTAGE, '{"ref":"main"}')
    assert_equal [OUTAGE, [5, 15, 30]], read_main(OUTAGE, OUTAGE, OUTAGE, OUTAGE)
  end

  def test_any_other_refusal_is_final
    refused = "command failed (gh api): gh: Not Found (HTTP 404)"
    assert_equal [refused, []], read_main(refused)
  end

  def test_the_fetch_of_main_waits_out_an_outage_too
    git_down = "command failed (git fetch): fatal: unable to access 'https://github.com/o/r/': The requested URL returned error: 502"
    # What git says when it gives up on a silent GitHub (GIT_HTTP_LOW_SPEED_TIME in testflight.yml).
    git_silent = "command failed (git fetch): error: RPC failed; curl 28 Operation too slow. Less than 1000 bytes/sec transferred the last 30 seconds"
    Dir.mktmpdir do |dir|
      waits = 0
      evidence = lambda do |runner|
        LiveCandidateEvidence.new(repository: "o/r", output_dir: dir, runner: runner, sleeper: ->(_) { waits += 1 })
      end
      runner = Class.new(AnsweringRunner) do
        def capture(*arguments, **options)
          # The checkout doesn't have main's commit yet.
          return CommandRunner::Result.new(stdout: "", stderr: "", status: 128) if arguments[1] == "cat-file"

          super
        end
      end.new(git_down, git_silent, "", "")
      capture_io { assert evidence.call(runner).main_ancestor?(SOURCE, MAIN) }
      assert_equal ["git fetch --no-tags", "git fetch --no-tags", "git fetch --no-tags", "git merge-base --is-ancestor"], runner.commands
      assert_equal 2, waits
    end
  end

  # Runs testflight.yml's own step against a gh that fails `failures` times first.
  def select_commit(failures, env = {})
    workflow = YAML.safe_load(File.read(File.expand_path("../../.github/workflows/testflight.yml", __dir__)), aliases: true)
    step = workflow.dig("jobs", "release-gate", "steps").find { |entry| entry["id"] == "select" }
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "gh"), <<~SH)
        #!/bin/bash
        echo call >> "#{dir}/calls"
        if (( $(wc -l < "#{dir}/calls") <= #{failures} )); then echo '{"message":"Server Error"}'; exit 1; fi
        echo #{SOURCE}
      SH
      File.write(File.join(dir, "sleep"), "#!/bin/bash\n")
      %w[gh sleep].each { |name| File.chmod(0o755, File.join(dir, name)) }
      out = File.join(dir, "out")
      _log, status = Open3.capture2e({ "PATH" => "#{dir}:#{ENV.fetch('PATH')}", "EVENT_NAME" => "workflow_run", "RUN_HEAD_SHA" => SOURCE,
                                       "SOURCE_SHA" => "", "ALLOW_ROLLBACK" => "", "ROLLBACK_REASON" => "", "ROLLBACK_NOTES" => "", "GITHUB_REPOSITORY" => "o/r", "GITHUB_SHA" => SOURCE,
                                       "GITHUB_OUTPUT" => out, "GITHUB_STEP_SUMMARY" => File.join(dir, "summary") }.merge(env), "bash", "-c", step.fetch("run"))
      [status.success?, File.exist?(out) ? File.read(out) : ""]
    end
  end

  def test_the_release_gate_asks_for_a_rollbacks_reason_and_notes_at_once
    asked = { "EVENT_NAME" => "workflow_dispatch", "SOURCE_SHA" => SOURCE, "ALLOW_ROLLBACK" => "true" }
    refute select_commit(0, asked.merge("ROLLBACK_NOTES" => "Back to Tuesday's build.")).first
    refute select_commit(0, asked.merge("ROLLBACK_REASON" => "a bad build", "ROLLBACK_NOTES" => " ")).first
    assert select_commit(0, asked.merge("ROLLBACK_REASON" => "a bad build", "ROLLBACK_NOTES" => "Back to Tuesday's build.")).first
  end

  def test_the_release_gate_waits_out_an_outage_and_never_guesses
    published = "kit_from=#{SOURCE}\nsource_sha=#{SOURCE}\npublish=true\n"
    assert_equal [true, published], select_commit(0)
    assert_equal [true, published], select_commit(3)
    assert_equal [false, ""], select_commit(4)
  end
end
