#!/usr/bin/env ruby
# frozen_string_literal: true

# Runs a test or build command, copying its output to a log. If for IDLE_SECONDS it writes nothing and none of its processes
# does any work, prints a sample of each process (what every thread is waiting in) and stops them, so a hang names its
# cause and costs minutes instead of the job's whole limit (#558). Silence alone proves nothing: healthy runs are quiet
# for up to 13 minutes while tests compile things.
#
#   ruby scripts/run-tests-and-sample-a-hang.rb LOG COMMAND [ARGUMENT...]

require "io/console"
require "pty"

IDLE_SECONDS = Float(ENV.fetch("SPOONJOY_TEST_IDLE_SECONDS", "300"))
CHECKS = 5

# The processor seconds used so far by a process and everything it started, by process id.
def work_done(root)
  children = Hash.new { |all, parent| all[parent] = [] }
  seconds = {}
  IO.popen(%w[ps -axo pid=,ppid=,time=], &:readlines).each do |line|
    pid, parent, time = line.split
    children[parent.to_i] << pid.to_i
    seconds[pid.to_i] = time.split(/[-:]/).reduce(0) { |total, part| (total * 60) + part.to_f }
  end
  found = [root]
  found.each { |pid| found.concat(children[pid]) }
  found.to_h { |pid| [pid, seconds.fetch(pid, 0)] }
end

# Whether anything was started or did a second of work between two looks. The looks are the whole quiet time apart: on a
# crowded Mac a process that is ready to run can get less than a second of processor time a minute.
def working?(before, now)
  now.any? { |pid, _| !before.key?(pid) } || now.sum { |pid, seconds| seconds - before.fetch(pid, 0) } >= 1
end

def stop(pid)
  Process.kill("KILL", pid)
rescue Errno::ESRCH
  nil
end

log_path, *command = ARGV
abort "usage: #{$PROGRAM_NAME} LOG COMMAND [ARGUMENT...]" if command.empty?

$stdout.sync = true
hung = false
# A terminal rather than a pipe: into a pipe, `swift test` holds back its last 16 KB of output, and a hang would lose
# exactly the lines that say which tests had finished.
reader, writer = PTY.open
writer.raw!
# TERM=dumb keeps colours and progress bars out of the log, which later checks read.
pid = spawn({ "TERM" => "dumb" }, *command, out: writer, err: writer)
# This end stays open until everything is read: a Mac's terminal can drop unread output when its last writer leaves.
ended, end_signal = IO.pipe
command_status = Thread.new { Process.wait2(pid).last.tap { end_signal.close } }

idle_checks = 0
last_work = {}
File.open(log_path, "wb") do |log|
  loop do
    ready, = IO.select([reader, ended], nil, nil, IDLE_SECONDS / CHECKS)
    if ready.nil?
      work = work_done(pid)
      if working?(last_work, work)
        last_work = work
        idle_checks = 0
        next
      end
      idle_checks += 1
      next if idle_checks < CHECKS

      idle_checks = 0
      work.each_key { |process| system("sample", process.to_s, "3", "-mayDie") }
      # Sampling takes a while. Tests that wrote something or ended meanwhile weren't hung.
      next if IO.select([reader, ended], nil, nil, 0)

      hung = true
      puts "::error::`#{command.first}` wrote nothing and did nothing for #{IDLE_SECONDS.to_i} seconds, so it was stopped. The samples above say what each process was waiting in; add them to #558."
      work.keys.reverse_each { |process| stop(process) }
      next
    end
    break unless ready.include?(reader)

    idle_checks = 0
    text = reader.readpartial(65_536)
    $stdout.write(text)
    log.write(text)
  end
end

status = command_status.value
exit 1 if hung
exit(status.exitstatus || 128 + status.termsig)
