# frozen_string_literal: true

# Run: ruby scripts/test/local_actions_exist_test.rb
#
# GitHub looks for a local action only when the job reaches the step, so a workflow that calls a deleted one waits for
# its Mac and then stops. This fails first.
require "minitest/autorun"
require "yaml"

class LocalActionsExistTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  FILES = Dir[File.join(ROOT, ".github/workflows/*.{yml,yaml}"), File.join(ROOT, ".github/actions/*/action.{yml,yaml}")]

  def uses(node)
    case node
    when Hash then [node["uses"], *node.values.flat_map { |value| uses(value) }].grep(String)
    when Array then node.flat_map { |value| uses(value) }
    else []
    end
  end

  def test_every_local_action_and_workflow_exists
    calls = FILES.flat_map do |file|
      uses(YAML.safe_load(File.read(file), aliases: true)).grep(%r{\A\./}).map { |path| [File.basename(file), path] }
    end
    refute_empty calls
    missing = calls.uniq.reject do |_, path|
      full = File.join(ROOT, path)
      path.end_with?(".yml", ".yaml") ? File.file?(full) : Dir[File.join(full, "action.{yml,yaml}")].any?
    end
    assert_empty missing, "a workflow calls a local action or workflow that isn't in the repository"
  end
end
