# frozen_string_literal: true

# Runs a job on one of ourostack's GitHub Macs and takes its result. GitHub often gives the spoonjoy organization no
# xcode-27 Mac: on 2026-12-25, with Ari's Mac out, it placed none of 15 such jobs while ourostack got 50 (#333). The
# work is the same script on the same commit; ourostack/spoonjoy-apple-builds only lends the Mac.
#
#   ruby scripts/borrow-mac.rb run JOB KEY=VALUE...   start JOB at GITHUB_SHA, wait, fail unless it passed
#   ruby scripts/borrow-mac.rb stop                   stop what `run` started, when this run is cancelled
#
# BORROW_TOKEN may write contents in that repository, which is what starting a run takes. GH_TOKEN only reads.
# What the job made is left in $RUNNER_TEMP/borrowed.
require "json"
require "open3"

module BorrowMac
  REPO = "ourostack/spoonjoy-apple-builds"
  TRIES = 3

  module_function

  def gh(*args, token: nil, input: nil)
    out, err, status = Open3.capture3(token ? { "GH_TOKEN" => token } : {}, "gh", *args, stdin_data: input.to_s)
    raise "gh #{args.first(2).join(' ')} failed: #{err.strip}" unless status.success?

    out
  end

  def pause(seconds) = sleep(seconds)

  # GitHub drops a request now and then. That says nothing about the build, so it is sent again.
  def insist(tries: 5)
    yield
  rescue RuntimeError, JSON::ParserError => e
    raise if (tries -= 1).zero?

    puts "#{e.message}. Asking again."
    pause(20)
    retry
  end

  def read(path) = insist { JSON.parse(gh("api", "repos/#{REPO}/actions/#{path}")) }

  # `stop` reads the id back: a stop joins the concurrency group of the run with its id, which cancels that run.
  def id_file(env) = File.join(env.fetch("RUNNER_TEMP"), "borrowed-id")

  def dispatch(type, id, env, extra = {})
    payload = extra.merge("id" => id, "sha" => env.fetch("GITHUB_SHA"))
    insist do
      gh("api", "repos/#{REPO}/dispatches", "--input", "-", token: env.fetch("BORROW_TOKEN"),
         input: JSON.generate("event_type" => type, "client_payload" => payload))
    end
  end

  def find(title)
    30.times do
      run = read("runs?event=repository_dispatch&per_page=50").fetch("workflow_runs").find { |r| r["display_title"] == title }
      return run if run

      pause(10)
    end
    nil
  end

  def finish(run)
    until (now = read("runs/#{run.fetch('id')}"))["status"] == "completed"
      pause(60)
    end
    now["conclusion"]
  end

  # GitHub never gave the job a Mac, or the Mac died and left a step open (#558). Only then is it asked for again.
  def lost?(run)
    read("runs/#{run.fetch('id')}/jobs").fetch("jobs").any? do |job|
      job["conclusion"] == "cancelled" &&
        (job["runner_name"].to_s.empty? || job["steps"].any? { |step| step["status"] == "in_progress" })
    end
  end

  def borrow(job, extra, env)
    1.upto(TRIES) do |try|
      id = [job, env.fetch("GITHUB_RUN_ID"), env.fetch("GITHUB_RUN_ATTEMPT"), try].join("-")
      File.write(id_file(env), id)
      dispatch(job, id, env, extra)
      unless (run = find("#{job} at #{env.fetch('GITHUB_SHA')} (#{id})"))
        puts "GitHub started no run for #{id}."
        next stop(env)
      end
      puts "#{job} waits for one of ourostack's Macs and runs there: #{run.fetch('html_url')}"
      conclusion = finish(run)
      return run if conclusion == "success"

      abort "::error::#{job} ended #{conclusion} on the borrowed Mac. Its log: #{run['html_url']}" unless lost?(run)
      puts "GitHub gave it no Mac, or the Mac died."
    end
    abort "::error::GitHub lost #{job} #{TRIES} times on borrowed Macs."
  end

  def stop(env) = File.exist?(id_file(env)) && dispatch("stop", File.read(id_file(env)), env)

  def main(argv = ARGV, env = ENV)
    $stdout.sync = true
    verb, job, *pairs = argv
    return stop(env) if verb == "stop"

    abort "usage: borrow-mac.rb run JOB [KEY=VALUE...] | stop" unless verb == "run" && job
    run = borrow(job, pairs.to_h { |pair| pair.split("=", 2) }, env)
    result = File.join(env.fetch("RUNNER_TEMP"), "borrowed")
    insist { gh("run", "download", run.fetch("id").to_s, "-R", REPO, "-n", "result", "-D", result) }
  end
end

BorrowMac.main if $PROGRAM_NAME == __FILE__
