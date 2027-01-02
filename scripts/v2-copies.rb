# frozen_string_literal: true

# Keeps this repository's copies of spoonjoy-v2's API recordings and contracts honest. docs/source/spoonjoy-v2-commit.txt
# names the spoonjoy-v2 commit they were taken from.
#
#   ruby scripts/v2-copies.rb check    # fail if a copy differs from the file at that commit
#   ruby scripts/v2-copies.rb restore  # put every copy back as it is at that commit
#   ruby scripts/v2-copies.rb update   # take every copy, and the commit, from spoonjoy-v2's main
#   ruby scripts/v2-copies.rb news     # open an issue when spoonjoy-v2's main has something newer; close it when not
#
# `check` runs on pull requests and main (v2-api-recordings.yml), so only a change here can fail it: compared with
# spoonjoy-v2's main, a new recording there turned this main red, and each open pull request with it (#722). `news` runs on
# a schedule (v2-news.yml). Both read a spoonjoy-v2 checkout with --source DIR; `check` reads GitHub without one.
# Tests: scripts/test/v2_copies_test.rb.
require "open3"
require "rbconfig"
require_relative "lib/github_issues"

class V2Copies
  ROOT = File.expand_path("..", __dir__)
  COMMIT_FILE = File.join(ROOT, "docs/source/spoonjoy-v2-commit.txt")
  # The script that compares each copy, and where its original is in spoonjoy-v2.
  COPIES = {
    "check-v2-api-recordings.rb" => "test/fixtures/native-api-recordings",
    "check-v2-kitchen-counter.rb" => "test/fixtures/native-contracts/kitchen-counter.json",
    "check-v2-ingredient-aisles.rb" => "test/fixtures/native-contracts/ingredient-aisles.json",
    "check-v2-cook-auto-timer.rb" => "test/fixtures/native-contracts/cook-auto-timer.json",
    "check-v2-universal-links.rb" => "test/fixtures/native-contracts/universal-links.json"
  }.freeze
  # What the comparing scripts exit with when a copy differs. A script that breaks exits 1, and is never news.
  DIFFERS = 3
  TITLE = "spoonjoy-v2 has newer API recordings or contracts to bring over"
  LABEL = "v2-recordings"

  def self.run(script, *args)
    out, status = Open3.capture2e(RbConfig.ruby, File.join(ROOT, "scripts", script), *args)
    [out, status.exitstatus]
  end

  def initialize(run: self.class.method(:run), commit_file: COMMIT_FILE)
    @run = run
    @commit_file = commit_file
  end

  def commit
    File.read(@commit_file).strip.tap do |text|
      raise "#{@commit_file} must hold one full spoonjoy-v2 commit" unless text.match?(/\A\h{40}\z/)
    end
  end

  # Compares every copy, so each reports on its own. Returns whether they all match.
  def check(source: nil)
    from = commit
    differences = differing(source ? nil : from, source)
    puts differences
    puts(differences.empty? ? "Every copy matches spoonjoy-v2 #{from}." : <<~HOW)
      Copies must match spoonjoy-v2 #{from}, named in docs/source/spoonjoy-v2-commit.txt.
      Edited one by hand? `ruby scripts/v2-copies.rb restore` puts them all back.
      Want what is on spoonjoy-v2's main now? `ruby scripts/v2-copies.rb update` takes it, and changes the commit too.
    HOW
    differences.empty?
  end

  def restore = take(commit)

  def update(to)
    take(to)
    File.write(@commit_file, "#{to}\n")
    puts "Every copy is now from spoonjoy-v2 #{to}. Run the *ContractTests suites, fix any model they report, and commit it all."
  end

  # One issue, however many times this looks. It closes itself once the copies have caught up.
  def news(source:, main:, issues:)
    differences = differing(nil, source)
    issue = issues.open_issue(TITLE)
    if differences.empty?
      return puts("Nothing newer in spoonjoy-v2 #{main}.") unless issue

      issues.comment(issue["number"], "The copies on `main` match spoonjoy-v2 #{main}.")
      return issues.update(issue["number"], "state" => "closed")
    end
    body = news_body(differences, main)
    return issues.update(issue["number"], "body" => body) if issue

    issues.ensure_label
    issues.create(TITLE, body)
  end

  private

  def take(ref)
    COPIES.each_key { |script| must(script, "--update", "--ref", ref) }
    must("generate-ingredient-aisles.rb")
  end

  def differing(ref, source)
    COPIES.filter_map do |script, path|
      out, code = @run.call(script, *(source ? ["--source", File.join(source, path)] : ["--ref", ref]))
      raise "#{script} broke:\n#{out}" unless [0, DIFFERS].include?(code)

      out.strip if code == DIFFERS
    end
  end

  def must(script, *args)
    out, code = @run.call(script, *args)
    raise "#{script} failed:\n#{out}" unless code.zero?

    puts out
  end

  def news_body(differences, main)
    <<~BODY
      spoonjoy-v2's `main` (spoonjoy/spoonjoy-v2@#{main}) has recordings or contracts this app doesn't have yet. Nothing here is failing. Until they come over, the app's tests don't read the newer answers.

      1. Run `ruby scripts/v2-copies.rb update`.
      2. Run the `*ContractTests` suites and fix any model they report.
      3. Commit both in one pull request.

      What differs:

      ```text
      #{differences.join("\n\n").delete("`")[0, 20_000]}
      ```

      `v2-news.yml` keeps this list current, and closes this issue once the copies on `main` match.
    BODY
  end
end

if $PROGRAM_NAME == __FILE__
  command, flag, source = ARGV
  sourced = flag == "--source" && source && ARGV.size == 3
  copies = V2Copies.new
  if command == "check" && (sourced || ARGV.size == 1)
    exit(copies.check(source: source))
  elsif command == "restore" && ARGV.size == 1
    copies.restore
  elsif command == "update" && ARGV.size == 1
    out, status = Open3.capture2("git", "ls-remote", "https://github.com/spoonjoy/spoonjoy-v2", "refs/heads/main")
    abort "Couldn't read spoonjoy-v2's main" unless status.success? && out.match?(/\A\h{40}\s/)
    copies.update(out[0, 40])
  elsif command == "news" && sourced
    issues = GitHubIssues.new(repo: ENV.fetch("GITHUB_REPOSITORY"), token: ENV.fetch("GH_TOKEN"), label: V2Copies::LABEL,
                              description: "spoonjoy-v2 has something newer to bring over")
    copies.news(source: source, main: ENV.fetch("V2_COMMIT"), issues: issues)
  else
    abort "Usage: ruby scripts/v2-copies.rb check [--source DIR] | restore | update | news --source DIR"
  end
end
