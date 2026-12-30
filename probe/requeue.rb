# spoonjoy-apple#854: gives each version of the script the real queue run that lost #792 its place, read only.
# ruby requeue.rb <folder of the source>
require "json"
require "open3"
require File.expand_path("scripts/rerun-unplaced-mac-jobs.rb", ARGV.fetch(0))
def read(path)
  out, status = Open3.capture2("gh", "api", path)
  abort "PROBE BROKEN: #{path}" unless status.success?
  JSON.parse(out)
end
repo = "repos/spoonjoy/spoonjoy-apple"
%w[52398103000].each do |id|
  run = read("#{repo}/actions/runs/#{id}")
  jobs = read("#{repo}/actions/runs/#{id}/attempts/1/jobs?per_page=100")["jobs"]
  jobs.each do |job|
    job["messages"] = job["conclusion"] == "cancelled" ? read("#{repo}/check-runs/#{job['id']}/annotations").map { |a| a["message"].to_s } : []
    puts "  #{job['name']}: #{job['conclusion']}, #{Array(job['steps']).size} steps, #{job['messages'].join(' / ')}" if job["conclusion"] != "success"
  end
  puts "  run #{id} (#{run['event']}): #{RerunUnplacedMacJobs.decide(event: run['event'], attempt: 1, jobs: jobs, branch: run['head_branch']).inspect}"
end
