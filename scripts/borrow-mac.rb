# frozen_string_literal: true

# Runs a job on one of ourostack's GitHub Macs and takes its result. GitHub often gives the spoonjoy organization no
# xcode-27 Mac: on 2026-12-25, with Ari's Mac out, it placed none of 15 such jobs while ourostack got 50 (#333). The
# work is the same script on the same commit; ourostack/spoonjoy-apple-builds only lends the Mac.
#
#   ruby scripts/borrow-mac.rb run JOB KEY=VALUE...   start JOB at GITHUB_SHA, wait, fail unless it passed
#   ruby scripts/borrow-mac.rb stop JOB               stop it, when this run is cancelled
#
# BORROW_TOKEN may write contents in that repository, which is what starting a run takes. GH_TOKEN only reads.
# What the job made is left in $RUNNER_TEMP/borrowed.
require "json"
require "open3"

module BorrowMac
  REPO = "ourostack/spoonjoy-apple-builds"
  POLL_SECONDS = 30
  FIND_SECONDS = 300

  module_function

  def gh(*args, token: nil, input: nil)
    out, err, status = Open3.capture3(token ? { "GH_TOKEN" => token } : {}, "gh", *args, stdin_data: input.to_s)
    raise "gh #{args.first(2).join(' ')} failed: #{err.strip}" unless status.success?

    out
  end

  # GitHub drops a read now and then. One lost answer says nothing about the build, so it is asked for again.
  def read(path)
    JSON.parse(gh("api", path))
  rescue RuntimeError, JSON::ParserError => e
    puts "Couldn't read the borrowed run (#{e.message}); asking again."
    nil
  end

  # Names this attempt's borrowed run: it is in the run's title, and a stop with the same id cancels the run.
  def id(job, env) = [job, env.fetch("GITHUB_RUN_ID"), env.fetch("GITHUB_RUN_ATTEMPT")].join("-")

  def dispatch(type, job, env, extra = {})
    payload = { "id" => id(job, env), "sha" => env.fetch("GITHUB_SHA") }.merge(extra)
    gh("api", "repos/#{REPO}/dispatches", "--input", "-", token: env.fetch("BORROW_TOKEN"),
       input: JSON.generate("event_type" => type, "client_payload" => payload))
  end

  def pause(seconds) = sleep(seconds)

  def find(title, tries: FIND_SECONDS / 10)
    tries.times do
      runs = read("repos/#{REPO}/actions/runs?event=repository_dispatch&per_page=50")
      run = runs&.fetch("workflow_runs")&.find { |r| r["display_title"].end_with?("(#{title})") }
      return run if run

      pause(10)
    end
    abort "::error::GitHub started no run in #{REPO} for #{title}."
  end

  def wait(run)
    state = nil
    loop do
      now = read("repos/#{REPO}/actions/runs/#{run.fetch('id')}")
      if now && now["status"] != state
        state = now["status"]
        puts "#{Time.now.utc.strftime('%H:%MZ')} #{state}"
      end
      return now["conclusion"] if state == "completed"

      pause(POLL_SECONDS)
    end
  end

  def run(job, extra, env)
    dispatch(job, job, env, extra)
    run = find(id(job, env))
    puts "#{job} runs on a Mac of ourostack's: #{run.fetch('html_url')}"
    File.write(env["GITHUB_STEP_SUMMARY"], "#{job} ran on a Mac of ourostack's: #{run['html_url']}\n", mode: "a") if env["GITHUB_STEP_SUMMARY"]
    conclusion = wait(run)
    abort "::error::#{job} ended #{conclusion} on the borrowed Mac. Its log: #{run['html_url']}" unless conclusion == "success"

    gh("run", "download", run.fetch("id").to_s, "-R", REPO, "-n", "result", "-D", File.join(env.fetch("RUNNER_TEMP"), "borrowed"))
  end

  def main(argv = ARGV, env = ENV)
    $stdout.sync = true
    verb, job, *pairs = argv
    case verb
    when "run" then run(job, pairs.to_h { |pair| pair.split("=", 2) }, env)
    when "stop" then dispatch("stop", job, env)
    else abort "usage: borrow-mac.rb run|stop JOB [KEY=VALUE...]"
    end
  end
end

BorrowMac.main if $PROGRAM_NAME == __FILE__
