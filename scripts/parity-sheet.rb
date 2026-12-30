# frozen_string_literal: true

# Usage: ruby scripts/parity-sheet.rb --web-run <spoonjoy-v2 Journeys run id> --native-run <spoonjoy-apple run id> --out <dir>
#        (the native run is the After TestFlight run on main, or a Journeys run started by hand on a branch)
#        ruby scripts/parity-sheet.rb --web-dir <dir> --native-dir <dir> --out <dir>
#        add --strict to fail on a side missing with no known reason, a known gap that has closed (GAPS) or a screen
#        the web shoots that SCREENS doesn't list, and
#        --no-images to classify the shots without composing the sheet (no ImageMagick needed)
#        ruby scripts/parity-sheet.rb --export-xcresult <bundle> --out <dir>
#        ruby scripts/parity-sheet.rb --check-shots <dir>
#        ruby scripts/parity-sheet.rb --find-web-run   (prints the spoonjoy-v2 Journeys run whose shots to pair)
#
# Builds the web/native parity contact sheet in <dir>: one <screen>-<device>-<scheme>.jpg per canonical pair (web
# left, native right, a grey panel for a missing side) and an index.html that labels every pair and gap. With run ids
# it downloads both runs' parity-shots artifacts (parity-shots on web; parity-shots-iphone, -ipad and -duo on native)
# with `gh run download` into <dir>/downloads. Any .xcresult under the native folder is exported with
# `xcrun xcresulttool export attachments` too. Needs gh, Xcode and ImageMagick (`magick`).
#
# --export-xcresult copies a result bundle's parity shots into <dir> under their canonical names; the Journeys
# workflow uploads that folder as a parity-shots artifact. Both it and --check-shots (a folder of parity-*.png, such as
# the Duo posture driver's) fail when a light shot's dark twin is missing or byte-identical to it.
require "fileutils"
require "optparse"
require "tmpdir"
require_relative "lib/parity_sheet"

WEB_REPO = "spoonjoy/spoonjoy-v2"
NATIVE_REPO = "spoonjoy/spoonjoy-apple"

options = { title: "Spoonjoy web/native parity" }
OptionParser.new do |parser|
  parser.on("--web-run ID") { |value| options[:web_run] = value }
  parser.on("--native-run ID") { |value| options[:native_run] = value }
  parser.on("--web-dir DIR") { |value| options[:web_dir] = value }
  parser.on("--native-dir DIR") { |value| options[:native_dir] = value }
  parser.on("--out DIR") { |value| options[:out] = value }
  parser.on("--title TEXT") { |value| options[:title] = value }
  parser.on("--export-xcresult BUNDLE") { |value| options[:export_xcresult] = value }
  parser.on("--check-shots DIR") { |value| options[:check_shots] = value }
  parser.on("--find-web-run") { options[:find_web_run] = true }
  parser.on("--strict") { options[:strict] = true }
  parser.on("--no-images") { options[:no_images] = true }
end.parse!
usage = "usage: parity-sheet.rb (--web-run ID | --web-dir DIR) (--native-run ID | --native-dir DIR) --out DIR, " \
        "or --export-xcresult BUNDLE --out DIR, or --check-shots DIR, or --find-web-run"

if options[:find_web_run]
  gh = lambda do |path, jq|
    output = IO.popen(["gh", "api", path, "--jq", jq], &:read)
    abort("failed: gh api #{path}") unless $?.success?
    output.split
  end
  commits = 20
  run = ParitySheet.web_shots_run(
    gh.call("repos/#{WEB_REPO}/commits?sha=main&per_page=#{commits}", ".[].sha"),
    ->(sha) { gh.call("repos/#{WEB_REPO}/actions/workflows/journeys.yml/runs?head_sha=#{sha}&status=success", ".workflow_runs[].id") },
    ->(id) { gh.call("repos/#{WEB_REPO}/actions/runs/#{id}/artifacts?per_page=100", ".artifacts[] | select(.expired | not) | .name") }
  )
  abort("no passing #{WEB_REPO} Journeys run with #{ParitySheet::WEB_SHOTS_ARTIFACT} for main's newest #{commits} commits") unless run
  puts run
  exit
end

if options[:check_shots]
  shots = ParitySheet.index(Dir.glob(File.join(File.expand_path(options[:check_shots]), "parity-*.png")))
  abort("no parity shots in #{options[:check_shots]}") if shots.empty?
  failure = ParitySheet.scheme_failure(shots)
  abort(failure) if failure
  puts "parity shots: #{shots.size} checked, every dark shot differs from its light shot"
  exit
end

abort(usage) unless options[:out]

out = File.expand_path(options[:out])

def run!(*argv)
  system(*argv) || abort("failed: #{argv.first(4).join(" ")}")
end

def export(bundle, folder)
  FileUtils.mkdir_p(folder)
  run!("xcrun", "xcresulttool", "export", "attachments", "--path", bundle, "--output-path", folder)
  ParitySheet.index_export(folder)
end

if options[:export_xcresult]
  Dir.mktmpdir("parity-export") do |folder|
    shots = export(options[:export_xcresult], folder)
    failure = ParitySheet.scheme_failure(shots)
    abort(failure) if failure
    copied = ParitySheet.collect(shots, out)
    puts "parity shots: #{copied.size} copied into #{out}"
  end
  exit
end

abort(usage) unless (options[:web_run] || options[:web_dir]) && (options[:native_run] || options[:native_dir])
FileUtils.mkdir_p(out)

web_dir = options[:web_dir] || File.join(out, "downloads", "web")
if options[:web_run]
  FileUtils.mkdir_p(web_dir)
  run!("gh", "run", "download", options[:web_run], "-R", WEB_REPO, "-p", "parity-shots*", "-D", web_dir)
end

native_dir = options[:native_dir] || File.join(out, "downloads", "native")
if options[:native_run]
  FileUtils.mkdir_p(native_dir)
  run!("gh", "run", "download", options[:native_run], "-R", NATIVE_REPO, "-p", "parity-shots*", "-D", native_dir)
end

web_paths = Dir.glob(File.join(web_dir, "**", "parity-*.png"))
web = ParitySheet.index(web_paths, side: :web)
native = ParitySheet.index(Dir.glob(File.join(native_dir, "**", "parity-*.png")))
Dir.glob(File.join(native_dir, "**", "*.xcresult")).sort.each_with_index do |bundle, number|
  native.merge!(export(bundle, File.join(out, "exports", "#{number}-#{File.basename(bundle, ".xcresult")}")))
end

pairs = ParitySheet.pairs(web: web, native: native)
unless options[:no_images]
  pairs.each { |pair| run!(*ParitySheet.compose_command(pair, File.join(out, pair.file_name))) }
  File.write(File.join(out, "index.html"), ParitySheet.index_html(pairs, title: options[:title]))
end

tally = ParitySheet.tally(pairs)
puts "parity sheet: #{tally[:complete]} of #{pairs.size} pairs complete (web #{web.size}, native #{native.size} shots); " \
     "#{tally[:platform]} platform-only, #{tally[:product]} product gaps, #{tally[:capture]} known capture gaps, " \
     "#{tally[:missing]} missing with no reason"
pairs.reject(&:complete?).each do |pair|
  missing = [pair.web ? nil : "web", pair.native ? nil : "native"].compact.join(" and ")
  puts "  #{pair.key}: no #{missing} (#{ParitySheet.classify(pair)})"
end
unlisted = ParitySheet.unlisted_web_screens(web_paths)
unlisted.each { |line| puts "  #{line}" }
puts File.join(out, "index.html") unless options[:no_images]

if options[:strict]
  failures = unlisted + ParitySheet.strict_failures(pairs) + ParitySheet.device_mismatches(pairs)
  unless failures.empty?
    warn "parity sheet: #{failures.size} strict failure(s):"
    failures.each { |failure| warn "  #{failure}" }
    exit 1
  end
  puts "parity sheet: strict, every web screen is listed, every missing side has a known reason, no known gap has closed, " \
       "and both sides of every pair are the same size in points"
end
