# frozen_string_literal: true

# Run: ruby scripts/test/v2_copies_test.rb
#
# A recording merged in spoonjoy-v2 turned this main red, and every open pull request with it (#722). Pull requests and main
# compare with the commit the copies are from, and only the scheduled look reads spoonjoy-v2's main.
require "fileutils"
require "minitest/autorun"
require "tmpdir"
require "yaml"
require_relative "../v2-copies"

class V2CopiesTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  COMMIT = "a" * 40
  NEWER = "b" * 40

  class FakeIssues
    attr_reader :log

    def initialize(open) = (@open, @log = open, [])
    def open_issue(_title) = @open ? { "number" => 7 } : nil
    def ensure_label = nil
    def create(title, body) = @log << [:create, title, body]
    def comment(number, text) = @log << [:comment, number, text]
    def update(number, fields) = @log << [:update, number, fields]
  end

  # Copies whose comparisons fail for the scripts in `differ`. Yields them, the calls they made and the commit file.
  def copies(differ: [], broken: nil, commit: COMMIT)
    Dir.mktmpdir do |dir|
      file = File.join(dir, "commit.txt")
      File.write(file, "#{commit}\n")
      calls = []
      run = lambda do |script, *args|
        calls << [script, *args]
        [script == broken ? "a backtrace" : "#{script} differs```", script == broken ? 1 : (differ.include?(script) ? 3 : 0)]
      end
      capture_io { yield V2Copies.new(run: run, commit_file: file), calls, file }
    end
  end

  def news(differ: [], open: false)
    issues = FakeIssues.new(open)
    copies(differ: differ) { |copies, _, _| copies.news(source: "v2", main: NEWER, issues: issues) }
    issues.log
  end

  def test_check_compares_every_copy_with_the_commit_it_is_from
    copies do |copies, calls, _|
      assert copies.check
      assert_equal V2Copies::COPIES.keys.map { |script| [script, "--ref", COMMIT] }, calls
    end
    copies(differ: [V2Copies::COPIES.keys.first]) do |copies, calls, _|
      refute copies.check(source: "v2")
      assert_equal V2Copies::COPIES.map { |script, path| [script, "--source", "v2/#{path}"] }, calls, "the others still report"
    end
  end

  def test_a_comparison_that_breaks_is_not_a_difference
    copies(broken: "check-v2-kitchen-counter.rb") do |copies, _, _|
      issues = FakeIssues.new(true)
      assert_raises(RuntimeError) { copies.news(source: "v2", main: NEWER, issues: issues) }
      assert_empty issues.log
      assert_raises(RuntimeError) { copies.check }
    end
  end

  def test_restore_puts_the_copies_back_without_moving_the_commit
    copies do |copies, calls, file|
      copies.restore
      assert_equal V2Copies::COPIES.keys.map { |script| [script, "--update", "--ref", COMMIT] } + [["generate-ingredient-aisles.rb"]], calls
      assert_equal "#{COMMIT}\n", File.read(file)
    end
  end

  def test_a_commit_that_can_move_is_refused
    ["main", "abc123", ""].each do |text|
      copies(commit: text) { |copies, _, _| assert_raises(RuntimeError) { copies.check } }
    end
  end

  def test_update_takes_every_copy_from_one_commit_and_writes_it_down
    copies do |copies, calls, file|
      copies.update(NEWER)
      assert_equal V2Copies::COPIES.keys.map { |script| [script, "--update", "--ref", NEWER] } + [["generate-ingredient-aisles.rb"]], calls
      assert_equal "#{NEWER}\n", File.read(file)
    end
    copies(broken: "check-v2-cook-auto-timer.rb") do |copies, _, file|
      assert_raises(RuntimeError) { copies.update(NEWER) }
      assert_equal "#{COMMIT}\n", File.read(file), "a half-done update must not name the new commit"
    end
  end

  def test_news_keeps_one_issue_and_closes_it_when_the_copies_catch_up
    assert_empty news
    opened = news(differ: ["check-v2-api-recordings.rb"])
    assert_equal [[:create, V2Copies::TITLE]], opened.map { |entry| entry.first(2) }
    assert_includes opened.first.last, "check-v2-api-recordings.rb differs"
    assert_includes opened.first.last, NEWER
    assert_equal 2, opened.first.last.scan("```").size, "a name from spoonjoy-v2 can't end the block it is in"
    assert_equal [:update], news(differ: ["check-v2-api-recordings.rb"], open: true).map(&:first), "no second issue, no comment"
    assert_equal [[:comment, 7], [:update, 7]], news(open: true).map { |entry| entry.first(2) }
    assert_equal({ "state" => "closed" }, news(open: true).last.last)
  end

  # The real scripts, on a spoonjoy-v2 checkout with one new recording.
  def test_the_real_comparisons_find_a_new_recording
    Dir.mktmpdir do |v2|
      V2Copies::COPIES.each_value { |path| FileUtils.mkdir_p(File.dirname(File.join(v2, path))) }
      FileUtils.cp_r(File.join(ROOT, "docs/source/spoonjoy-v2-api-recordings"), File.join(v2, "test/fixtures/native-api-recordings"))
      %w[kitchen-counter ingredient-aisles cook-auto-timer universal-links].each do |name|
        FileUtils.cp(File.join(ROOT, "docs/source/spoonjoy-v2-#{name}.json"), File.join(v2, "test/fixtures/native-contracts/#{name}.json"))
      end
      capture_io { assert V2Copies.new.check(source: v2) }
      index = File.join(v2, "test/fixtures/native-api-recordings/index.json")
      File.write(index, JSON.generate(JSON.parse(File.read(index)) << { "name" => "brand-new" }))
      File.write(File.join(File.dirname(index), "brand-new.json"), "{}")
      out, = capture_io { refute V2Copies.new.check(source: v2) }
      assert_includes out, "missing here: brand-new.json"
      FileUtils.rm(File.join(v2, "test/fixtures/native-contracts/kitchen-counter.json"))
      assert_raises(RuntimeError) { V2Copies.new.check(source: v2) }
    end
  end

  def test_only_the_scheduled_look_reads_spoonjoy_v2s_main
    ref = lambda do |name|
      YAML.load_file(File.join(ROOT, ".github/workflows", name))["jobs"].values.flat_map { |job| job["steps"] }
          .find { |step| step.dig("with", "repository") == "spoonjoy/spoonjoy-v2" }.dig("with", "ref")
    end
    assert_equal "${{ steps.v2.outputs.commit }}", ref.("v2-api-recordings.yml")
    assert_equal "main", ref.("v2-news.yml")
  end
end
