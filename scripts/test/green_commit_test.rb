# frozen_string_literal: true

# Run: ruby scripts/test/green_commit_test.rb
#
# Publish only from green: TestFlight acts on a commit only
# after its own Native push run passed every check main requires.
require "minitest/autorun"
require "fileutils"
require "tmpdir"
require "yaml"
require_relative "../lib/green_commit"

class GreenCommitTest < Minitest::Test
  SHA = "a" * 40
  ROOT = File.expand_path("../..", __dir__)

  def queue_run(changes = {})
    { "id" => 5, "head_sha" => SHA, "event" => "merge_group", "path" => ".github/workflows/native.yml" }.merge(changes)
  end

  def green_jobs(names = GreenCommit::REQUIRED_CHECKS)
    names.map { |name| { "name" => name, "status" => "completed", "conclusion" => "success" } }
  end

  # The queue passed the same commit, so a push run skips the Mac checks and the queue's results stand in for them.
  def test_a_skipped_check_counts_only_when_the_queue_passed_every_check_on_that_commit
    skipped = green_jobs.map { |job| job["name"] == "Contracts" ? job : job.merge("conclusion" => "skipped") }
    check = lambda do |queue_jobs, run: queue_run|
      GreenCommit.with_queue_checks(skipped, SHA, Queue.new({ SHA => run }, { 5 => queue_jobs }, {}))
    end
    assert_equal green_jobs, check.(green_jobs)
    GreenCommit::REQUIRED_CHECKS.each do |name|
      red = green_jobs.map { |job| job["name"] == name ? job.merge("conclusion" => "cancelled") : job }
      assert_equal skipped, check.(red), name
      assert_equal skipped, check.(green_jobs.reject { |job| job["name"] == name }), name
    end
    assert_equal skipped, check.(green_jobs, run: queue_run("head_sha" => "b" * 40))
    assert_equal skipped, check.(green_jobs, run: queue_run("event" => "pull_request"))
    assert_equal skipped, check.(green_jobs, run: queue_run("path" => ".github/workflows/other.yml"))
  end

  # Reins journeys and Native scenario verifier were jobs of their own until #811, and a rollback may pick such a commit.
  def test_an_older_commits_queue_run_counts_only_when_its_reins_and_verifier_jobs_passed
    ["Reins journeys", "Native scenario verifier"].each do |name|
      { "success" => true, "skipped" => true, "failure" => false, "cancelled" => false, nil => false }.each do |conclusion, counts|
        jobs = green_jobs + [{ "name" => name, "status" => "completed", "conclusion" => conclusion }]
        checks = GreenCommit.queue_checks([queue_run], sha: SHA) { jobs }
        assert_equal counts, !checks.nil?, "#{name} #{conclusion.inspect}"
      end
    end
  end

  def test_the_queues_pass_never_hides_a_check_that_failed_on_main
    failed = green_jobs.map { |job| job["name"] == "App bundle" ? job.merge("conclusion" => "failure") : job }
    assert_equal failed, GreenCommit.with_queue_checks(failed, SHA, Queue.new({ SHA => queue_run }, { 5 => green_jobs }, {}))
  end

  # The queue's runs by commit, their jobs by run, and each commit's parent and changed files. Fails on anything else.
  Queue = Struct.new(:queue_runs, :run_jobs, :commits) do
    def runs(sha) = [queue_runs[sha]].compact
    def jobs(run_id) = run_jobs.fetch(run_id)
    def parent(sha) = commits.dig(sha, :parent)

    def comparison(base, head)
      raise "asked for another comparison" unless base == parent(head)

      { "files" => commits.fetch(head).fetch(:files) }
    end
  end

  def changed(*paths) = paths.map { |path| { "filename" => path } }

  def test_the_mac_checks_carry_over_only_files_they_cant_read
    base = "b" * 40
    carried = lambda do |files, base_jobs = green_jobs|
      runs = { base => queue_run("head_sha" => base), SHA => queue_run("id" => 6) }
      own = green_jobs.map { |job| job["name"] == "Contracts" ? job : job.merge("conclusion" => "skipped") }
      GreenCommit.checks_for(SHA, Queue.new(runs, { 5 => base_jobs, 6 => own }, { SHA => { parent: base, files: files } }))
    end
    assert_equal ["App bundle", "Swift tests"], carried.(changed("changes/a-tale.md", ".github/workflows/feel.yml")).keys.sort,
                 "Contracts reads those files, so it never carries over"
    assert_nil carried.(changed("changes/a-tale.md", "Sources/SpoonjoyCore/A.swift"))
    assert_nil carried.([{ "filename" => "changes/a.md", "previous_filename" => "docs/source/a.md" }]), "a file moved out of what they read"
    assert_nil carried.(changed(*Array.new(300) { |n| "changes/#{n}.md" })), "GitHub cuts the list there"
    assert_nil carried.(nil)
    red = green_jobs.map { |job| job["name"] == "App bundle" ? job.merge("conclusion" => "failure") : job }
    assert_nil carried.(changed("changes/a-tale.md"), red), "the commit before failed"
  end

  def test_a_failed_mac_check_in_between_stops_the_look_back
    a, b, c = %w[a b c].map { |letter| letter * 40 }
    look = lambda do |conclusion|
      between = green_jobs.map { |job| job["name"] == "Contracts" ? job : job.merge("conclusion" => conclusion) }
      runs = { b => queue_run("id" => 6, "head_sha" => b), c => queue_run("head_sha" => c) }
      commits = { a => { parent: b, files: changed("changes/a.md") }, b => { parent: c, files: changed("changes/b.md") } }
      GreenCommit.checks_for(a, Queue.new(runs, { 5 => green_jobs, 6 => between }, commits))
    end
    refute_nil look.("skipped")
    assert_nil look.("failure")
  end

  def test_the_verifier_parses_with_the_ruby_the_swift_tests_run_it_with
    skip "only on a Mac" unless RUBY_PLATFORM.include?("darwin") && File.executable?("/usr/bin/ruby")

    %w[scripts/lib/green_commit.rb scripts/verify-testflight-release-candidate.rb].each do |path|
      assert system("/usr/bin/ruby", "-c", File.join(ROOT, path), out: File::NULL), path
    end
  end

  def test_it_looks_past_commits_the_queue_skipped_and_stops_at_one_that_could_matter
    a, b, c = %w[a b c].map { |letter| letter * 40 }
    safe = changed("changes/a-tale.md")
    look = lambda do |middle|
      commits = { a => { parent: b, files: safe }, b => { parent: c, files: middle } }
      GreenCommit.checks_for(a, Queue.new({ c => queue_run("head_sha" => c) }, { 5 => green_jobs }, commits))
    end
    refute_nil look.(safe)
    assert_nil look.(changed("Package.swift"))
  end

  def test_what_decides_or_feeds_a_mac_check_is_never_on_the_list
    %w[.github/workflows/native.yml .github/workflows/journeys.yml .github/workflows/feel-each-build.yml .github/workflows/testflight.yml .github/actions/select-xcode/action.yml
       .github/scripts/calm-new-simulator.py scripts/lib/green_commit.rb scripts/pick-mac-runner.rb scripts/fail-on-warning.rb Package.swift
       Gemfile.lock docs/source/spoonjoy-v2-commit.txt docs/native-justification.md config/app-shortcuts.json changes].each do |path|
      refute GreenCommit.unread?(path), path
    end
    %w[changes/a.md changes/released/1.3.2/a.md scripts/test/a_test.rb .github/workflows/feel.yml].each { |path| assert GreenCommit.unread?(path), path }
  end

  # A skip is only true if the job can't read what changed, so both delete the list before anything else runs.
  def test_both_mac_jobs_delete_those_files_before_they_check_anything
    jobs = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/native.yml"))).fetch("jobs")
    %w[swift-tests app-bundle].each do |id|
      steps = jobs.fetch(id).fetch("steps")
      at = steps.index { |step| step["run"].to_s.include?("GreenCommit.delete_unread_files") }
      refute_nil at, id
      refute steps[at].key?("if") || steps[at].key?("continue-on-error"), id
      allowed = /\Aactions\/checkout@|\Aruby\/setup-ruby@/
      steps.first(at).each { |step| assert(step["uses"].to_s.match?(allowed) || step["name"] == "Use the local Mac's Ruby 3.3", "#{id}: #{step["name"]}") }
    end
  end

  def test_it_deletes_only_the_listed_files
    Dir.mktmpdir do |dir|
      paths = %w[changes/released/a.md .github/workflows/feel.yml .github/workflows/native.yml Package.swift .git/changes/a]
      paths.each { |path| FileUtils.mkdir_p(File.dirname(File.join(dir, path))); File.write(File.join(dir, path), "") }
      capture_io { GreenCommit.delete_unread_files(dir) }
      assert_equal paths.drop(2).sort, paths.select { |path| File.exist?(File.join(dir, path)) }.sort
      assert_raises(RuntimeError) { GreenCommit.delete_unread_files(dir) }
    end
  end

  def test_required_checks_match_natives_job_names
    native = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/native.yml")))
    names = native.fetch("jobs").values.map { |job| job["name"] }
    GreenCommit::REQUIRED_CHECKS.each { |name| assert_includes names, name }
    agents = File.read(File.join(ROOT, "AGENTS.md"))
    GreenCommit::REQUIRED_CHECKS.each { |name| assert_includes agents, "`#{name}`" }
  end

  def test_testflight_publishes_only_a_green_commit
    testflight = File.read(File.join(ROOT, "scripts/verify-testflight-release-candidate.rb"))
    assert_includes testflight, "GreenCommit::REQUIRED_CHECKS"
  end
end
