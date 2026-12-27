# frozen_string_literal: true

# Run: ruby scripts/test/app_store_workflow_test.rb
#
# Runs the App Store workflow's own shell, word for word, against a made-up GitHub: a bare repository for origin and a
# small gh that remembers pull requests in files.
require "minitest/autorun"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "yaml"

# Git's background upkeep would still be writing to a repository while the test deletes it.
ENV.update("GIT_CONFIG_COUNT" => "2", "GIT_CONFIG_KEY_0" => "maintenance.auto", "GIT_CONFIG_VALUE_0" => "false",
           "GIT_CONFIG_KEY_1" => "gc.auto", "GIT_CONFIG_VALUE_1" => "0")

class AppStoreWorkflowTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  WORKFLOW = YAML.safe_load(File.read(File.join(ROOT, ".github/workflows/app-store.yml")), aliases: true)
  BRANCH = "changelog/retire-live-tales"

  # Fails once for the command named in $GH_STATE/fail. A pull request is open while $GH_STATE/open exists. It is
  # in the merge queue while $GH_STATE/queued exists, and joins it just after the next look while $GH_STATE/joins does.
  GH = <<~'BASH'
    #!/bin/bash
    set -euo pipefail
    echo "$1 ${2:-} ${3:-}" >> "$GH_STATE/calls"
    if [[ -f "$GH_STATE/fail" && "$(cat "$GH_STATE/fail")" == "$1 $2" ]]; then rm "$GH_STATE/fail"; echo "HTTP 502" >&2; exit 1; fi
    case "$1 $2" in
      "pr list")
        [[ -f "$GH_STATE/open" ]] && ours='{"number":7,"isCrossRepository":false}' || ours=""
        filter="${@: -1}"
        echo "[{\"number\":666,\"isCrossRepository\":true}${ours:+,$ours}]" | jq -r "$filter" ;;
      "issue list")
        if [[ "$*" == *number,title* ]]; then
          jq -Rn '[inputs | {number: 9, title: .}]' < <(cat "$GH_STATE/issues" 2>/dev/null) | jq -r "${@: -1}"
        else cat "$GH_STATE/issues" 2>/dev/null || true; fi ;;
      "issue close") rm "$GH_STATE/issues" ;;
      "issue create") echo "$4" >> "$GH_STATE/issues"; echo "$6" >> "$GH_STATE/bodies" ;;
      "pr create") touch "$GH_STATE/open"; echo "https://github.com/spoonjoy/spoonjoy-apple/pull/7" ;;
      "pr merge") [[ "$3" == 7 && "$4" == --auto ]] ;;
      "api /users/ouro-current[bot]") echo 42 ;;
      "api graphql")
        # GitHub takes the number only as a number, which is -F and not -f.
        [[ " $* " == *" -F owner=spoonjoy "*"-F name=spoonjoy-apple "*"-F number=7 "*"{ isInMergeQueue }"* ]] || { echo "bad query" >&2; exit 1; }
        [[ -f "$GH_STATE/queued" ]] && queued=true || queued=false
        if [[ -f "$GH_STATE/joins" ]]; then mv "$GH_STATE/joins" "$GH_STATE/queued"; fi
        echo "{\"data\":{\"repository\":{\"pullRequest\":{\"isInMergeQueue\":$queued}}}}" | jq -r "${@: -1}" ;;
      *) echo "unexpected gh $*" >&2; exit 1 ;;
    esac
  BASH

  def step(job, name)
    WORKFLOW.dig("jobs", job, "steps").find { |found| found["name"] == name } || flunk("no step #{name}")
  end

  def setup
    @tmp = Dir.mktmpdir("app-store-workflow-")
    @repo = File.join(@tmp, "repo")
    @state = File.join(@tmp, "state")
    bin = File.join(@tmp, "bin")
    [@repo, @state, bin].each { |dir| FileUtils.mkdir_p(dir) }
    File.write(File.join(bin, "gh"), GH, perm: 0o755)
    @env = { "PATH" => "#{bin}:#{File.dirname(RbConfig.ruby)}:#{ENV.fetch('PATH')}", "GH_STATE" => @state, "GH_TOKEN" => "x",
             "GITHUB_REPOSITORY" => "spoonjoy/spoonjoy-apple", "APP_SLUG" => "ouro-current", "GITHUB_STEP_SUMMARY" => File.join(@tmp, "summary") }
             .merge(WORKFLOW.dig("jobs", "retire", "env"))
    git("init", "-q", "-b", "main")
    git("config", "user.email", "test@example.com")
    git("config", "user.name", "Test")
    FileUtils.mkdir_p(File.join(@repo, "scripts/lib"))
    %w[scripts/changelog.rb scripts/lib/changelog.rb].each { |path| FileUtils.cp(File.join(ROOT, path), File.join(@repo, path)) }
    write_tale("live", "A tale that is live.")
    write_tale("waiting", "A tale the Mac waits for.")
    @live = commit("live")
    write_tale("waiting", "A tale told better since.")
    commit("newer")
    system("git", "clone", "-q", "--bare", @repo, File.join(@tmp, "origin.git"), exception: true)
    git("remote", "add", "origin", File.join(@tmp, "origin.git"))
    git("fetch", "-q", "origin")
  end

  def teardown
    FileUtils.remove_entry(@tmp)
  end

  def git(*args)
    out, status = Open3.capture2e("git", "-C", @repo, *args)
    raise "git #{args.join(' ')}: #{out}" unless status.success?

    out.strip
  end

  def write_tale(slug, body)
    FileUtils.mkdir_p(File.join(@repo, "changes"))
    File.write(File.join(@repo, "changes/#{slug}.md"), "---\ntestflight: #{body}\n---\n#{body}\n")
  end

  def commit(message)
    git("add", "-A")
    git("commit", "-q", "-m", message)
    git("rev-parse", "HEAD")
  end

  # What a fresh checkout of main sees, then the job's two shell steps.
  def run_retire(ios: @live, mac: @live)
    git("switch", "-q", "main")
    git("fetch", "-q", "--prune", "origin")
    git("reset", "-q", "--hard", "origin/main")
    ["Take the live tales out of changes", "Open or update the pull request"].each do |name|
      answers = { "${{ needs.release.outputs.ios_live_sha }}" => ios, "${{ needs.release.outputs.mac_live_sha }}" => mac }
      env = @env.merge(step("retire", name)["env"].slice("IOS_SHA", "MAC_SHA").transform_values { |value| answers.fetch(value) })
      out, status = Open3.capture2e(env, "bash", "-c", step("retire", name)["run"], chdir: @repo)
      return [out, status] unless status.success?

      @last = [out, status]
    end
    @last
  end

  def assert_ran(result)
    assert result.last.success?, result.first
  end

  def branch_sha
    out, = Open3.capture2("git", "-C", File.join(@tmp, "origin.git"), "rev-parse", "--verify", "-q", "refs/heads/#{BRANCH}")
    out.strip
  end

  def calls(name)
    path = File.join(@state, "calls")
    File.exist?(path) ? File.readlines(path, chomp: true).grep(/\A#{name}/) : []
  end

  def report(ios: "", mac: "")
    found = step("release", "Report a live build that crashes")
    answers = { "${{ steps.candidate.outputs.ios_live_crashed }}" => ios, "${{ steps.candidate.outputs.mac_live_crashed }}" => mac }
    assert_ran Open3.capture2e(@env.merge(found["env"].slice("IOS", "MAC").transform_values { |value| answers.fetch(value) }),
                               "bash", "-c", found["run"], chdir: @repo)
  end

  def test_a_live_build_that_crashes_opens_one_issue
    report
    assert_empty calls("issue create")
    2.times { report(ios: "1.2 (156)") }
    report(ios: "1.2 (156)", mac: "1.1 (44)")
    report(ios: "1.2.1 (170)")
    assert_equal ["Spoonjoy for iPhone 1.2 (156) crashes on TestFlight, and it is live",
                  "Spoonjoy for Mac 1.1 (44) crashes on TestFlight, and it is live",
                  "Spoonjoy for iPhone 1.2.1 (170) crashes on TestFlight, and it is live"],
                 File.readlines(File.join(@state, "issues"), chomp: true)
  end

  def test_it_opens_one_pull_request_and_leaves_it_alone_while_it_is_right
    assert_ran run_retire
    assert_equal "D\tchanges/live.md", git("diff", "--name-status", "main", branch_sha)
    first = branch_sha
    git("switch", "-q", "main")
    write_tale("other", "Something else merged.")
    commit("main moves on")
    git("push", "-q", "origin", "main")

    assert_ran run_retire
    assert_equal first, branch_sha, "pushing again would lose its place in the merge queue"
    assert_equal 1, calls("pr create").length
    assert_equal 2, calls("pr merge 7").length
  end

  # A second live tale on main, and an origin that refuses every change to the retirement's branch, as GitHub does while
  # its pull request is in the merge queue.
  def another_tale_goes_live_and_the_branch_is_locked
    git("switch", "-q", "main")
    write_tale("second", "Another live tale.")
    live = commit("another")
    git("push", "-q", "origin", "main")
    @lock = File.join(@tmp, "origin.git/hooks/update")
    FileUtils.mkdir_p(File.dirname(@lock))
    File.write(@lock, "#!/bin/bash\n[[ \"$1\" != refs/heads/#{BRANCH} ]]\n", perm: 0o755)
    live
  end

  # "joins" is a pull request that enters the queue between the check and the push.
  %w[queued joins].each do |state|
    define_method("test_a_pull_request_in_the_merge_queue_is_left_alone_and_a_later_run_takes_out_the_rest_#{state}") do
      assert_ran run_retire
      first = branch_sha
      live = another_tale_goes_live_and_the_branch_is_locked
      FileUtils.touch(File.join(@state, state))
      result = run_retire(ios: live, mac: live)
      assert_ran result
      assert_match(/#7 is in the merge queue, so it was left alone/, result.first)
      assert_equal first, branch_sha

      # The queue merges it. Its branch stays until this workflow deletes it or pushes over it.
      FileUtils.rm([@lock, File.join(@state, "queued"), File.join(@state, "open")])
      git("switch", "-q", "main")
      git("cherry-pick", first)
      git("push", "-q", "origin", "main")
      assert_ran run_retire(ios: live, mac: live)
      assert_equal "changes/second.md\nchanges/waiting.md", git("diff", "--name-only", "main", branch_sha)
      assert_equal 2, calls("pr create").length
    end
  end

  %w[queued joins].each do |state|
    define_method("test_a_queued_branch_is_not_deleted_when_nothing_is_left_to_retire_#{state}") do
      assert_ran run_retire
      first = branch_sha
      another_tale_goes_live_and_the_branch_is_locked
      write_tale("live", "A tale told again.")
      commit("tell it again")
      git("push", "-q", "origin", "main")
      refute run_retire.last.success?, "a refusal for another reason still fails"
      FileUtils.touch(File.join(@state, state))
      assert_ran run_retire
      assert_equal first, branch_sha
    end
  end

  def test_a_push_refused_for_another_reason_still_fails
    assert_ran run_retire
    live = another_tale_goes_live_and_the_branch_is_locked
    refute run_retire(ios: live, mac: live).last.success?
  end

  def test_an_open_pull_request_follows_a_tale_edited_on_main
    write_tale("second", "Another live tale.")
    live = commit("another")
    git("push", "-q", "origin", "main")
    assert_ran run_retire(ios: live, mac: live)
    assert_equal "changes/live.md\nchanges/second.md\nchanges/waiting.md", git("diff", "--name-only", "main", branch_sha)
    git("switch", "-q", "main")
    write_tale("live", "A tale told again.")
    commit("tell it again")
    git("push", "-q", "origin", "main")

    assert_ran run_retire(ios: live, mac: live)
    assert_equal "changes/second.md\nchanges/waiting.md", git("diff", "--name-only", "main", branch_sha)
    assert_equal 1, calls("pr create").length
  end

  def test_each_platform_is_compared_with_its_own_live_build
    %w[ios mac].each do |platform|
      write_tale("#{platform}-only", "A tale for one.")
      path = File.join(@repo, "changes/#{platform}-only.md")
      File.write(path, File.read(path).sub("---\n", "---\nplatforms: [#{platform}]\n"))
    end
    newer = commit("two tales for one platform each")
    git("push", "-q", "origin", "main")

    { "ios-only" => { ios: newer, mac: @live }, "mac-only" => { ios: @live, mac: newer } }.each do |slug, live|
      assert_ran run_retire(**live)
      assert_equal ["changes/live.md", "changes/#{slug}.md"].sort, git("diff", "--name-only", "main", branch_sha).split("\n")
    end
  end

  def test_a_run_that_failed_half_way_is_finished_by_the_next_one
    ["pr create", "pr merge"].each do |command|
      FileUtils.rm_rf(Dir.glob(File.join(@state, "*")))
      File.write(File.join(@state, "fail"), command)
      refute run_retire.last.success?, command
      assert_ran run_retire
      assert_path_exists File.join(@state, "open")
      assert_equal "pr merge 7", calls("pr").last
    end
  end

  def test_the_branch_goes_once_nothing_is_left_to_retire
    assert_ran run_retire
    git("push", "-q", "origin", "#{branch_sha}:refs/heads/main")
    assert_ran run_retire
    assert_empty branch_sha
  end

  # A pull request that edits a tale while the retirement waits must not lose its words, whichever merges first.
  def test_an_edit_merged_at_the_same_time_conflicts_and_is_not_lost
    assert_ran run_retire
    retirement = branch_sha
    git("switch", "-q", "-C", "edit", "origin/main")
    write_tale("live", "A tale told again.")
    edit = commit("tell it again")
    [[retirement, edit], [edit, retirement]].each do |first, second|
      git("switch", "-q", "-C", "queue", first)
      _, status = Open3.capture2e("git", "-C", @repo, "cherry-pick", second)
      refute status.success?, "the queue must refuse the second one"
      git("cherry-pick", "--abort")
    end
  end

  def test_each_platform_is_sent_on_its_own_answer
    release = WORKFLOW.dig("jobs", "release")
    script = step("release", "Choose each platform's build and write its listing")["run"]
    fake = File.join(@tmp, "bin", "ruby")
    File.write(fake, <<~'BASH', perm: 0o755)
      #!/bin/bash
      while [[ $# -gt 0 ]]; do case "$1" in --platform) platform="$2" ;; --github-output) out="$2" ;; esac; shift; done
      [[ "$platform" == IOS ]] && printf 'send=true\nsha=def\nlive_sha=abc\n' >> "$out" || printf 'send=false\nsha=def\nlive_sha=\n' >> "$out"
    BASH
    env = @env.merge("RUNNER_TEMP" => @tmp, "GITHUB_OUTPUT" => File.join(@tmp, "outputs"))
    out, status = Open3.capture2e(env, "bash", "-c", script, chdir: @repo)
    assert status.success?, out
    outputs = File.readlines(File.join(@tmp, "outputs"), chomp: true).to_h { |line| line.split("=", 2) }

    assert_equal({ "ios_send" => "true", "ios_sha" => "def", "ios_live_sha" => "abc", "mac_send" => "false", "mac_sha" => "def", "mac_live_sha" => "" }, outputs)
    read = release["outputs"].values + release["steps"].map { |step| step["if"].to_s } + step("release", "Find the photographs of each build's commit")["env"].values
    used = read.join(" ").scan(/steps\.candidate\.outputs\.(\w+)/).flatten
    assert_equal outputs.keys.sort, used.sort, "every answer is read, and nothing is read that isn't written"
    assert_match(/ios_send == 'true'/, step("release", "iPhone and iPad")["if"])
    assert_match(/mac_send == 'true'/, step("release", "Mac")["if"])
  end

  # The conditions are read the way GitHub reads them, for the hourly run (which has no inputs) and for a preview.
  def test_a_preview_changes_nothing_on_github
    runs = lambda do |condition, preview|
      known = { "inputs.preview" => preview, "github.ref" => "refs/heads/main", "vars.OURO_CURRENT_CLIENT_ID" => "id" }
      ruby = condition.to_s.delete_prefix("${{").delete_suffix("}}").gsub(/\b(always|success|failure)\(\)/) { $1 == "failure" ? "false" : "true" }
      eval(ruby.gsub(/'[^']*'|[a-z][\w-]*(?:\.[\w-]+)+/) { |word| word.start_with?("'") ? word : known.fetch(word, "success").inspect }) # rubocop:disable Security/Eval
    end
    writers = WORKFLOW["jobs"].flat_map do |id, job|
      steps = job["steps"].select { |found| "#{found['run']} #{found['uses']}".match?(%r{gh (issue|pr) (create|close|comment|edit|merge)|git push|actions/cache/save|create-github-app-token}) }
      steps.map { |found| [found["name"], [job["if"], found["if"]].compact, id] }
    end
    assert_equal %w[release release release retire retire], writers.map(&:last), "the steps that write, or sign in to"
    writers.each do |name, conditions, _|
      assert conditions.all? { |condition| runs.call(condition, nil) }, "#{name} belongs in an ordinary run"
      refute conditions.all? { |condition| runs.call(condition, true) }, "#{name} must not run in a preview"
    end
  end

  # One platform's failure leaves only its own folder out, and the action holds a version whose folder is not there.
  def test_a_platform_whose_screenshots_fail_has_no_folder_and_the_other_has_its_own
    File.write(File.join(@tmp, "bin", "node"), <<~'BASH', perm: 0o755)
      #!/bin/bash
      while [[ $# -gt 0 ]]; do case "$1" in --rev) rev="$2" ;; --out) out="$2" ;; esac; shift; done
      [[ "$rev" != bad ]] && mkdir -p "$out"
    BASH
    make = step("release", "Make the screenshots")
    { "bad" => %w[mac], "good" => %w[ios mac] }.each do |ios, folders|
      FileUtils.mkdir_p(File.join(@tmp, ios, "store-pictures/ios/phone/half-restored")) if ios == "bad"
      env = @env.merge("RUNNER_TEMP" => File.join(@tmp, ios), "IOS_SHA" => ios, "MAC_SHA" => "good", "IOS_RUN" => "1", "MAC_RUN" => "",
                       "IOS_KEY" => "k", "MAC_KEY" => "k")
      _, status = Open3.capture2e(env, "bash", "-c", make["run"], chdir: @repo)
      assert_equal ios == "good", status.success?, "only a whole set is kept for the next run"
      assert_equal folders, Dir.children(File.join(@tmp, ios, "store-pictures")).sort
    end
    assert_equal true, make["continue-on-error"], "the action says why it held the version"
    { "iPhone and iPad" => "ios", "Mac" => "mac" }.each do |name, folder|
      asked = step("release", name)["with"]
      assert_equal "${{ runner.temp }}/store-pictures/#{folder}", asked["screenshots"]
      assert_equal [true, "${{ inputs.preview || false }}"], asked.values_at("whole-listing", "preview"), "a preview must send nothing"
    end
  end

  # Whatever goes wrong before the action, it still runs, because only the action says why a version is held.
  def test_nothing_about_pictures_or_reports_can_stop_the_action
    steps = WORKFLOW.dig("jobs", "release", "steps")
    first = steps.index { |found| found["id"] == "candidate" } + 1
    last = steps.index { |found| found["name"] == "iPhone and iPad" }
    before = steps[first...last]
    assert_operator before.length, :>=, 5
    before.each do |found|
      assert_equal true, found["continue-on-error"], found["name"]
      assert_operator found.fetch("timeout-minutes"), :<=, 12, found["name"]
    end
  end

  def test_photographs_that_cannot_be_found_leave_the_other_platforms_alone
    File.write(File.join(@tmp, "bin", "node"), <<~'BASH', perm: 0o755)
      #!/bin/bash
      [[ "$*" != *"--rev bad"* ]] && printf 'run=1
key=k
'
    BASH
    env = @env.merge("RUNNER_TEMP" => @tmp, "GITHUB_OUTPUT" => File.join(@tmp, "found"), "IOS_SHA" => "bad", "MAC_SHA" => "good")
    _, status = Open3.capture2e(env, "bash", "-c", step("release", "Find the photographs of each build's commit")["run"], chdir: @repo)
    refute status.success?
    assert_equal "mac_run=1\nmac_key=k\n", File.read(File.join(@tmp, "found"))
  end

  def test_screenshots_without_photographs_open_one_issue_and_close_it_when_they_have_some
    %w[ios mac].each { |name| FileUtils.mkdir_p(File.join(@tmp, "store-pictures", name)) }
    say = lambda do |text|
      File.write(File.join(@tmp, "store-pictures/ios/missing.txt"), text)
      File.write(File.join(@tmp, "store-pictures/mac/missing.txt"), "")
      assert_ran Open3.capture2e(@env.merge("RUNNER_TEMP" => @tmp), "bash", "-c",
                                 step("release", "Report screenshots that need new photographs")["run"], chdir: @repo)
    end
    say.call("")
    assert_empty calls("issue (create|close)")
    2.times { say.call("ipad-13: kitchen\n") }
    assert_equal 1, calls("issue create").length
    assert_includes File.read(File.join(@state, "bodies")), "ipad-13: kitchen"
    say.call("")
    assert_equal ["issue close 9"], calls("issue close")
  end

  def test_the_action_that_sends_reads_the_tags_of_its_own_platform
    { "iPhone and iPad" => %w[IOS testflight/ios/], "Mac" => %w[MAC_OS testflight/mac/] }.each do |name, expected|
      assert_equal expected, step("release", name)["with"].values_at("platforms", "build-tags")
    end
  end
end
