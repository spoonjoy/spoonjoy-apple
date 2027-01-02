# frozen_string_literal: true

require "minitest/autorun"
require_relative "../lib/demo_kitchen_capture"

# The checked-in demo kitchen, as the files a Mac capture opens.
class DemoKitchenCaptureTest < Minitest::Test
  LISTING = File.expand_path("../../distribution/app-store", __dir__)
  KITCHEN = JSON.parse(File.read(File.join(LISTING, "review-demo-kitchen.json")))
  FIXTURE = JSON.parse(File.read(File.expand_path("../../Sources/SpoonjoyCore/Fixtures/recipes-fixture.json", __dir__)))["recipes"][0]

  def kitchen(data = KITCHEN) = DemoKitchenCapture.new(data, covers: File.join(LISTING, "review-demo-covers"), account_id: "chef_x")

  def test_every_recipe_has_a_photo_that_exists_and_belongs_to_the_signed_in_chef
    kitchen.recipes.each do |recipe|
      assert File.file?(recipe["coverImageUrl"].delete_prefix("file://")), recipe["title"]
      assert_equal "chef_x", recipe["chef"]["id"]
    end
    assert_equal KITCHEN["chefs"]["demo"]["recipes"].size + 1, kitchen.recipes.map { |recipe| recipe["id"] }.uniq.size
  end

  def test_the_capture_opens_the_galette_and_the_orchard
    assert_equal ["recipe_lemon_pantry_pasta", "Honeycrisp Galette"], kitchen.recipes.first.values_at("id", "title")
    orchard = kitchen.cookbooks.find { |book| book["id"] == "cookbook_weeknights" }
    assert_equal ["The Orchard", 5], orchard.values_at("title", "recipeCount")
    assert_includes orchard["recipes"].map { |recipe| recipe["title"] }, "Honeycrisp Galette"
  end

  def test_a_fork_has_its_own_change_and_names_the_cook_it_came_from
    fork = kitchen.recipes.last
    assert_equal "Brown Butter Apple Crumble, with pecans", fork["title"]
    topping = fork["steps"].find { |step| step["ingredients"].any? { |item| item["name"] == "pecans" } }
    assert_includes topping["description"], "pecans"
    source = fork["attribution"]["sourceRecipe"]
    assert_equal ["Brown Butter Apple Crumble", "tim"], [source["title"], source["chef"]["username"]]
  end

  # The app decodes these files, so each recipe needs every field the fixture has.
  def test_a_recipe_has_the_fixtures_fields
    recipe = kitchen.recipes.first
    assert_equal FIXTURE.keys.sort, recipe.keys.sort
    assert_equal FIXTURE["attribution"].keys.sort, recipe["attribution"].keys.sort
    assert_equal FIXTURE["steps"][0].keys.sort, recipe["steps"][0].keys.sort
    assert_equal FIXTURE["steps"][0]["ingredients"][0].keys.sort, recipe["steps"][0]["ingredients"][0].keys.sort
  end

  def test_the_files_keep_everything_but_the_kitchen
    store = kitchen.sync_store("accountID" => "chef_x", "cachedRecords" => ["old"])
    assert_equal "chef_x", store["accountID"]
    assert_equal %w[cookbook recipe shoppingItem], store["cachedRecords"].map { |record| record["kind"] }.uniq.sort
    state = kitchen.app_state("lastOpenedRoute" => "shopping-list", "shoppingList" => { "id" => "list", "items" => [] })
    assert_equal ["list", 7], [state["shoppingList"]["id"], state["shoppingList"]["items"].size]
    assert_equal({ "lastOpenedRoute" => "kitchen" }, kitchen.app_state("lastOpenedRoute" => "kitchen"))
  end

  def test_an_item_with_no_aisle_and_a_missing_photo_stop_the_capture
    data = Marshal.load(Marshal.dump(KITCHEN))
    data["chefs"]["demo"]["shoppingList"] << { "name" => "mystery", "quantity" => 1, "unit" => "g", "checked" => false }
    assert_raises(KeyError) { kitchen(data).shopping_items }
    data["chefs"]["demo"]["recipes"][0]["coverPhoto"] = "gone.jpg"
    assert_match(/has no cover/, assert_raises(RuntimeError) { kitchen(data).recipes }.message)
  end
end
