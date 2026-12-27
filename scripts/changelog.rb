#!/usr/bin/env ruby
# frozen_string_literal: true

# Changelog fragments (changes/README.md). Deterministic: the same commit always gives the same text.
#
#   ruby scripts/changelog.rb validate                     every waiting fragment fits the rules
#   ruby scripts/changelog.rb whats-new --platform IOS     print every waiting tale for IOS or MAC_OS, in order
#   ruby scripts/changelog.rb check-pr --base SHA --head SHA [--labels a,b]
#                                                          the pull request carries a fragment if it changes the app
#   ruby scripts/changelog.rb testflight-notes [--since REV]
#                                                          print What to Test for HEAD, counted from REV (HEAD^ if not given).
#                                                          The publish counts from the platform's last build instead:
#                                                          scripts/verify-testflight-release-candidate.rb
#   ruby scripts/changelog.rb retire [--ios REV] [--mac REV]
#                                                          delete each tale that is live on every platform it is for.
#                                                          REV is the commit of that platform's live build. The App
#                                                          Store workflow runs this.

require "json"
require "open3"
require "optparse"
require "tmpdir"
require_relative "lib/changelog"

ROOT = File.expand_path("..", __dir__)
DIR = File.join(ROOT, "changes")

def git(*args)
  out, err, status = Open3.capture3("git", "-C", ROOT, *args)
  abort "git #{args.join(' ')} failed: #{err.strip}" unless status.success?
  out
end

# The fragments waiting at rev, written to a new folder.
def fragments_folder_at(rev)
  folder = Dir.mktmpdir("shipped-")
  git("ls-tree", "--name-only", rev, "changes/").lines.map(&:strip).select { |path| Changelog.fragment_path?(path) }.each do |path|
    File.write(File.join(folder, File.basename(path)), git("show", "#{rev}:#{path}"))
  end
  folder
end

def name_status(from, to)
  git("diff", "--name-status", "--no-renames", from, to).lines.map { |line| line.chomp.split("\t", 2) }
end

command = ARGV.shift
options = { labels: [], since: "HEAD^" }
OptionParser.new do |opts|
  opts.on("--platform P") { |v| options[:platform] = v }
  opts.on("--base SHA") { |v| options[:base] = v }
  opts.on("--head SHA") { |v| options[:head] = v }
  opts.on("--labels LIST") { |v| options[:labels] = v.split(",").map(&:strip) }
  opts.on("--since REV") { |v| options[:since] = v }
  opts.on("--subject TEXT") { |v| options[:subject] = v }
  Changelog::PLATFORMS.each { |platform| opts.on("--#{platform} REV") { |v| (options[:live] ||= {})[platform] = v } }
end.parse!

begin
  case command
  when "validate"
    fragments = Changelog.load!(DIR)
    Changelog::PLATFORMS.each { |platform| puts "#{platform}: #{fragments.count { |f| f.for?(platform) }} fragment(s) waiting" }
  when "whats-new"
    platform = Changelog::STORE_PLATFORMS.fetch(options[:platform]) { abort "--platform is IOS or MAC_OS" }
    puts Changelog.whats_new(Changelog.load!(DIR), platform)
  when "check-pr"
    abort "check-pr needs --base and --head" unless options[:base] && options[:head]
    base = git("merge-base", options[:base], options[:head]).strip
    errors = Changelog.load(DIR).last
    errors += Changelog.check_pull_request(changes: name_status(base, options[:head]), labels: options[:labels])
    if errors.empty?
      puts "Changelog: fine."
    else
      errors.each { |error| puts "::error::#{error}" }
      exit 1
    end
  when "testflight-notes"
    added = Changelog.added_slugs(git("diff", "--name-status", "--no-renames", options[:since], "HEAD"))
    subject = options[:subject] || git("log", "-1", "--format=%s", "HEAD").strip
    puts Changelog.testflight_notes(Changelog.load!(DIR), added_slugs: added, subject: subject)
  when "retire"
    moved = Changelog.retire(DIR, shipped: options.fetch(:live, {}).transform_values { |rev| fragments_folder_at(rev) })
    puts(moved.empty? ? "No waiting tale is live on every platform it is for." : "Retired: #{moved.join(', ')}")
  else
    abort File.read(__FILE__).lines.grep(/^#   /).join
  end
rescue Changelog::Error => e
  e.message.lines.each { |line| warn "::error::#{line.chomp}" }
  exit 1
end
