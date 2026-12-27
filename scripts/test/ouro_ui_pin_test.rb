# frozen_string_literal: true

# Run: ruby scripts/test/ouro_ui_pin_test.rb
require "minitest/autorun"
require_relative "../lib/ouro_ui_pin"

class OuroUIPinTest < Minitest::Test
  def package(requirement)
    %(dependencies: [\n    .package(url: "https://github.com/ourostack/ouro-ui-apple.git", #{requirement})\n])
  end

  def test_a_release_is_an_exact_version
    assert_equal({ "kind" => "exactVersion", "version" => "0.2.1" }, OuroUIPin.requirement(package(%(exact: "0.2.1"))))
  end

  def test_a_release_candidate_is_an_exact_version
    assert_equal({ "kind" => "exactVersion", "version" => "0.3.0-rc.2" }, OuroUIPin.requirement(package(%(exact: "0.3.0-rc.2"))))
  end

  def test_a_full_commit_is_a_revision
    sha = "3f448500423e9f05acf31c9f52902776b56b7c6e"
    assert_equal({ "kind" => "revision", "revision" => sha }, OuroUIPin.requirement(package(%(revision: "#{sha}"))))
  end

  def test_anything_that_can_move_is_refused
    assert_nil OuroUIPin.requirement(package(%(branch: "main")))
    assert_nil OuroUIPin.requirement(package(%(from: "0.2.1")))
    assert_nil OuroUIPin.requirement(package(%(revision: "3f44850")))
    assert_nil OuroUIPin.requirement(package(%(exact: "0.3")))
    assert_nil OuroUIPin.requirement(package(%("0.2.1"..."0.3.0")))
  end

  def test_the_repository_pin_is_exact
    assert OuroUIPin.requirement(File.read(File.expand_path("../../Package.swift", __dir__)))
  end

  def test_a_workflow_names_a_release_by_its_tag_and_a_commit_as_it_is
    sha = "3f448500423e9f05acf31c9f52902776b56b7c6e"
    assert_equal "v0.2.1", OuroUIPin.ref(package(%(exact: "0.2.1")))
    assert_equal sha, OuroUIPin.ref(package(%(revision: "#{sha}")))
    assert_nil OuroUIPin.ref(package(%(branch: "main")))
  end

  # A workflow left behind runs one version's checks on an app built with another (#738).
  def test_every_workflow_names_the_repository_pin
    root = File.expand_path("../..", __dir__)
    pin = OuroUIPin.ref(File.read(File.join(root, "Package.swift")))
    refs = Dir[File.join(root, ".github/workflows/*.yml")].to_h { |path| [File.basename(path), OuroUIPin.workflow_refs(File.read(path))] }.reject { |_, found| found.empty? }
    assert_equal({ "feel-each-build.yml" => [pin, pin], "testflight.yml" => [pin, pin] }, refs)
  end
end
