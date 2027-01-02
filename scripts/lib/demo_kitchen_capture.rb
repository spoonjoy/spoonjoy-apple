# frozen_string_literal: true

require "json"
require_relative "review_demo_kitchen"

# The App Review demo kitchen (distribution/app-store/review-demo-kitchen.json and its covers) as the files the app
# keeps on disk, so a Mac capture shows the same recipes as the iPhone and iPad store pictures with no sign-in.
# scripts/capture-native-screenshots.sh writes its small fixture kitchen first; this replaces what is in it.
class DemoKitchenCapture
  # The capture opens its recipe and cookbook by these IDs, so the ones it should show carry them.
  LEAD_RECIPE = "galette"
  LEAD_COOKBOOK = "The Orchard"
  LEAD_RECIPE_ID = "recipe_lemon_pantry_pasta"
  LEAD_COOKBOOK_ID = "cookbook_weeknights"

  # Where Spoonjoy files each thing on the demo list (IngredientAisleMatch). A new item needs its aisle here.
  AISLES = {
    "Honeycrisp apples" => %w[produce apple], "unsalted butter" => %w[dairy milk], "apple cider" => %w[produce apple],
    "all-butter puff pastry" => %w[other package], "crème fraîche" => %w[dairy milk], "walnut halves" => %w[pantry package],
    "cinnamon sticks" => %w[spices pot]
  }.freeze

  def initialize(kitchen, covers:, account_id:, username: "johnny", friend: "tim")
    @kitchen = kitchen
    @demo = kitchen.fetch("chefs").fetch("demo")
    @covers = covers
    @chef = { "id" => account_id, "username" => username }
    @friend_chef = { "id" => "chef_demo_friend", "username" => friend }
  end

  def recipes
    @recipes ||= begin
      own = @demo.fetch("recipes").sort_by { |recipe| recipe["key"] == LEAD_RECIPE ? 0 : 1 }
      forks = @demo.fetch("forks").map do |fork|
        original = ReviewDemoKitchen.fork_source(@kitchen, fork)
        original.merge(fork.slice("key", "title", "coverPhoto"), "original" => original, "steps" => ReviewDemoKitchen.fork_steps(original, fork))
      end
      (own + forks).each_with_index.map { |recipe, index| recipe_payload(recipe, index) }
    end
  end

  def cookbooks
    @demo.fetch("cookbooks").each_with_index.map do |book, index|
      id = cookbook_id(book)
      inside = book.fetch("recipes").map { |key| recipes.find { |recipe| recipe["id"] == recipe_id(key) } }
      raise "#{book['title']} holds a recipe the demo kitchen doesn't have" if inside.any?(&:nil?)

      { "id" => id, "title" => book.fetch("title"), "chef" => @chef, "recipeCount" => inside.size,
        "coverImageUrls" => inside.first(4).map { |recipe| recipe["coverImageUrl"] }, **links("cookbooks", id, book.fetch("title")),
        "createdAt" => day(index), "updatedAt" => day(index),
        "recipes" => inside.map { |recipe| recipe.except("steps", "cookbooks") } }
    end
  end

  def shopping_items
    @demo.fetch("shoppingList").each_with_index.map do |item, index|
      aisle, icon = AISLES.fetch(item.fetch("name"))
      { "id" => "item_demo_#{index}", **item.slice("name", "quantity", "unit", "checked"),
        "checkedAt" => item["checked"] ? day(index) : nil, "deletedAt" => nil, "categoryKey" => aisle, "iconKey" => icon,
        "sortIndex" => index, "updatedAt" => day(index) }
    end
  end

  # The app's saved records, in the shape of native-sync-store.json.
  def sync_store(existing)
    records = { "recipe" => recipes, "shoppingItem" => shopping_items, "cookbook" => cookbooks }.flat_map do |kind, items|
      items.map { |item| { "kind" => kind, "resourceID" => item.fetch("id"), "payload" => item, "serverRevision" => nil } }
    end
    existing.merge("cachedRecords" => records)
  end

  # native-app-state.json carries the list again, on the route that shows it.
  def app_state(existing)
    list = existing["shoppingList"]
    list ? existing.merge("shoppingList" => list.merge("chef" => @chef, "items" => shopping_items)) : existing
  end

  private

  def recipe_id(key) = key == LEAD_RECIPE ? LEAD_RECIPE_ID : "recipe_demo_#{key.downcase}"

  def cookbook_id(book) = book["title"] == LEAD_COOKBOOK ? LEAD_COOKBOOK_ID : "cookbook_#{book['title'].downcase.tr(' ', '_')}"

  # The newest first, a day apart, in the order given.
  def day(index) = format("2026-06-%02dT12:00:00.000Z", 28 - index)

  def links(kind, id, title)
    url = "https://spoonjoy.app/#{kind}/#{id}"
    credit = { "creditText" => "#{title} by #{@chef['username']} on Spoonjoy", "canonicalUrl" => url }
    { "href" => "/#{kind}/#{id}", "canonicalUrl" => url, "attribution" => credit }
  end

  def recipe_payload(recipe, index)
    id = recipe_id(recipe.fetch("key"))
    links = links("recipes", id, recipe.fetch("title"))
    links["attribution"] = links["attribution"].merge("sourceUrl" => nil, "sourceHost" => nil, "sourceRecipe" => source(recipe["original"]))
    books = @demo.fetch("cookbooks").select { |book| book.fetch("recipes").include?(recipe["key"]) }
    { "id" => id, **recipe.slice("title", "description", "servings"), "chef" => @chef, **cover(recipe), **links,
      "createdAt" => day(index), "updatedAt" => day(index),
      "steps" => recipe.fetch("steps").each_with_index.map { |step, at| step_payload(id, step, at) },
      "cookbooks" => books.map { |book| { "id" => cookbook_id(book), "title" => book["title"], **links("cookbooks", cookbook_id(book), "").slice("href", "canonicalUrl") } } }
  end

  # The "forked from" line under a fork's title.
  def source(original)
    return unless original

    id = "recipe_friend_#{original.fetch('key')}"
    { "id" => id, "title" => original.fetch("title"), "chef" => @friend_chef, "href" => "/recipes/#{id}",
      "canonicalUrl" => "https://spoonjoy.app/recipes/#{id}", "deleted" => false }
  end

  def cover(recipe)
    path = File.join(@covers, recipe.fetch("coverPhoto"))
    raise "#{recipe['title']} has no cover at #{path}" unless File.file?(path)

    { "coverImageUrl" => "file://#{path}", "coverProvenanceLabel" => nil, "coverSourceType" => "chef-upload", "coverVariant" => "image" }
  end

  def step_payload(recipe_id, step, at)
    { "id" => "#{recipe_id}_step_#{at}", "stepNum" => at + 1, **step.slice("stepTitle", "description", "duration"),
      "ingredients" => step.fetch("ingredients").each_with_index.map do |item, index|
        { "id" => "#{recipe_id}_step_#{at}_#{index}", **item.slice("name", "quantity", "unit") }
      end }
  end
end
