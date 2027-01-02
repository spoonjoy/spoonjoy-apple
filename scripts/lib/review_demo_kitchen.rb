# frozen_string_literal: true

require "json"
require "net/http"
require "securerandom"
require "uri"

# Seeds the App Review demo kitchen on spoonjoy.app from distribution/app-store/review-demo-kitchen.json.
# Every write is preceded by a read, so a run against a complete kitchen changes nothing, and a run after
# the account was deleted recreates it. Passwords come from the environment and are never printed.
module ReviewDemoKitchen
  USERNAME = /\A[A-Za-z0-9._-]{3,50}\z/
  # Checked-in CC0 and public-domain photos the seeder uploads as covers (sources in SOURCES.md there).
  COVERS_DIR = File.expand_path("../../distribution/app-store/review-demo-covers", __dir__)

  module_function

  def cover_photo_path(recipe)
    File.join(COVERS_DIR, recipe["coverPhoto"].to_s)
  end

  # Problems that would make the API reject the kitchen, found without the network.
  def validate(kitchen)
    errors = []
    chefs = kitchen.fetch("chefs")
    recipe_keys = {}
    chefs.each do |chef_key, chef|
      errors << "#{chef_key}: email is missing" unless chef["email"].to_s.include?("@")
      %w[usernameEnv passwordEnv].each { |field| errors << "#{chef_key}: #{field} is missing" if chef[field].to_s.empty? }
      titles = []
      Array(chef["recipes"]).each do |recipe|
        label = "#{chef_key}.#{recipe['key']}"
        recipe_keys[label] = true
        titles << recipe["title"]
        errors << "#{label}: title must be 1-200 characters" unless (1..200).cover?(recipe["title"].to_s.strip.length)
        errors << "#{label}: description is over 2,000 characters" if recipe["description"].to_s.length > 2000
        errors << "#{label}: coverPhoto #{recipe['coverPhoto']} is not in #{COVERS_DIR}" unless cover_photo?(recipe)
        errors << "#{label}: needs at least one step" if Array(recipe["steps"]).empty?
        errors.concat(step_errors(label, recipe))
      end
      Array(chef["forks"]).each do |fork|
        recipe_keys["#{chef_key}.#{fork['key']}"] = true
        titles << fork["title"]
        errors << "#{chef_key}.#{fork['key']}: coverPhoto #{fork['coverPhoto']} is not in #{COVERS_DIR}" unless cover_photo?(fork)
      end
      titles.tally.each { |title, count| errors << "#{chef_key}: title #{title} is used #{count} times" if count > 1 }
    end
    chefs.each do |chef_key, chef|
      Array(chef["forks"]).each do |fork|
        errors.concat(fork_errors(kitchen, "#{chef_key}.#{fork['key']}", fork))
      end
      Array(chef["cookbooks"]).each do |cookbook|
        cookbook["recipes"].each do |key|
          errors << "cookbook #{cookbook['title']}: #{key} is not one of #{chef_key}'s recipes" unless recipe_keys["#{chef_key}.#{key}"]
        end
      end
    end
    Array(kitchen["cooks"]).each do |cook|
      errors << "cook by #{cook['by']}: no such chef" unless chefs.key?(cook["by"])
      errors << "cook on #{cook['recipe']}: no such recipe" unless recipe_keys[cook["recipe"]]
    end
    errors
  end

  def step_errors(label, recipe)
    errors = []
    names = []
    Array(recipe["steps"]).each_with_index do |step, index|
      where = "#{label} step #{index + 1}"
      errors << "#{where}: description is required" if step["description"].to_s.strip.empty?
      duration = step["duration"]
      errors << "#{where}: duration must be a positive whole number of minutes" unless duration.nil? || (duration.is_a?(Integer) && duration.positive?)
      Array(step["ingredients"]).each do |ingredient|
        names << ingredient["name"].to_s.strip.downcase
        errors << "#{where}: #{ingredient['name']} needs a unit" if ingredient["unit"].to_s.strip.empty?
        quantity = ingredient["quantity"]
        errors << "#{where}: #{ingredient['name']} quantity must be 0.001-99999" unless quantity.is_a?(Numeric) && quantity >= 0.001 && quantity <= 99_999
      end
    end
    names.tally.each { |name, count| errors << "#{label}: ingredient #{name} appears #{count} times" if count > 1 }
    errors
  end

  def fork_errors(kitchen, label, fork)
    original = fork_source(kitchen, fork)
    return ["#{label}: fork source #{fork['from']} is not a recipe"] unless original

    titles = original["steps"].map { |step| step["stepTitle"] }
    unknown = Array(fork["changes"]).map { |change| change["stepTitle"] } - titles
    return unknown.map { |title| "#{label}: #{fork['from']} has no step called #{title}" } if unknown.any?

    steps = fork_steps(original, fork)
    return ["#{label}: has the same ingredients and steps as #{fork['from']}"] if steps == original["steps"]

    step_errors(label, "steps" => steps)
  end

  def fork_source(kitchen, fork)
    chef_key, key = fork["from"].to_s.split(".", 2)
    Array(kitchen.dig("chefs", chef_key, "recipes")).find { |recipe| recipe["key"] == key }
  end

  # The original's steps with the fork's own changes made to them.
  def fork_steps(original, fork)
    original["steps"].map do |step|
      change = Array(fork["changes"]).find { |entry| entry["stepTitle"] == step["stepTitle"] }
      next step unless change

      step.merge(change.slice("description"), "ingredients" => step["ingredients"] + Array(change["addIngredients"]))
    end
  end

  def cover_photo?(recipe)
    recipe["coverPhoto"].to_s.match?(/\A[\w-]+\.jpg\z/) && File.file?(cover_photo_path(recipe))
  end

  class Error < StandardError; end

  class Http
    attr_reader :base

    def initialize(base)
      @base = URI(base)
    end

    def json(method, path, token: nil, body: nil, ok: [200, 201])
      call(method, path, token: token, ok: ok) do |request|
        next unless body

        request["Content-Type"] = "application/json"
        request.body = JSON.generate(body)
      end
    end

    # Posts fields plus one JPEG as multipart/form-data.
    def upload(path, token:, fields:, file:)
      call(:post, path, token: token, ok: [200, 201]) do |request|
        parts = fields.map { |name, value| [name, value.to_s] }
        parts << ["photo", File.binread(file), { filename: File.basename(file), content_type: "image/jpeg" }]
        request.set_form(parts, "multipart/form-data")
      end
    end

    def call(method, path, token:, ok:)
      attempts = 0
      loop do
        attempts += 1
        request = Net::HTTP.const_get(method.capitalize).new(URI.join(@base, path))
        request["Accept"] = "application/json"
        request["Authorization"] = "Bearer #{token}" if token
        # Cook-session writes must carry the site's own origin, even with a bearer token.
        request["Origin"] = "#{@base.scheme}://#{@base.host}#{":#{@base.port}" unless @base.port == @base.default_port}"
        yield request
        response = perform(request)
        parsed = response.body.to_s.empty? ? {} : (JSON.parse(response.body) rescue { "raw" => response.body[0, 200] })
        status = response.code.to_i
        if retryable?(status) && attempts < 6
          backoff(parsed, attempts)
          next
        end
        return [status, parsed] if ok == :any || ok.include?(status)
        raise Error, "#{method.upcase} #{path} returned #{status}: #{error_text(parsed)}"
      end
    end

    def form(path, fields)
      attempts = 0
      loop do
        attempts += 1
        request = Net::HTTP::Post.new(URI.join(@base, path))
        request.set_form_data(fields)
        response = perform(request)
        status = response.code.to_i
        if retryable?(status) && attempts < 6
          backoff({}, attempts)
          next
        end
        return status
      end
    end

    private

    def perform(request)
      Net::HTTP.start(@base.host, @base.port, use_ssl: @base.scheme == "https", read_timeout: 60) { |http| http.request(request) }
    end

    def retryable?(status)
      [429, 502, 503, 504].include?(status)
    end

    def backoff(parsed, attempts)
      hinted = parsed.dig("error", "details", "retryAfterSeconds").to_i
      sleep([hinted, 2**attempts].max.clamp(1, 60))
    end

    def error_text(parsed)
      error = parsed["error"]
      return parsed.to_s[0, 300] unless error.is_a?(Hash)

      [error["code"], error["message"], error["details"]&.to_json].compact.join(" ")
    end
  end

  class Seeder
    attr_reader :log

    def initialize(kitchen:, http:, env:, out: $stdout)
      @kitchen = kitchen
      @http = http
      @env = env
      @out = out
      @tokens = {}
      @sign_ins = {}
      @cookbook_ids = {}
      @usernames = {}
      @recipe_ids = {}
      @changes = 0
    end

    def run
      # The friend chef goes first: the demo chef forks the friend's recipe.
      order = @kitchen["chefs"].keys.sort_by { |key| Array(@kitchen["chefs"][key]["forks"]).empty? ? 0 : 1 }
      order.each do |chef_key|
        chef = @kitchen["chefs"][chef_key]
        sign_in_or_create(chef_key, chef)
        Array(chef["recipes"]).each { |recipe| ensure_recipe(chef_key, recipe) }
      end
      order.each do |chef_key|
        chef = @kitchen["chefs"][chef_key]
        Array(chef["forks"]).each { |fork| ensure_fork(chef_key, fork) }
        Array(chef["cookbooks"]).each { |cookbook| ensure_cookbook(chef_key, cookbook) }
        ensure_shopping_list(chef_key, chef["shoppingList"]) if chef["shoppingList"]
      end
      Array(@kitchen["cooks"]).each { |cook| ensure_cook(cook) }
      order.each { |chef_key| clear_cooking_now(chef_key) }
      order.each do |chef_key|
        chef = @kitchen["chefs"][chef_key]
        (Array(chef["recipes"]) + Array(chef["forks"])).each { |recipe| ensure_cover(chef_key, recipe) }
      end
      say "#{@changes} change(s). Kitchens: #{@usernames.values.map { |name| "#{@http.base}/users/#{name}" }.join(', ')}"
      @changes
    end

    # What a DEBUG build of the app needs to open the seeded kitchen as the demo chef without typing a password: the
    # contents of its debug-auth-session.json (FileBackedTokenVault, AuthSession) and spoonjoy:// links to the
    # screens the Duo tour photographs. Call after run. The session holds live tokens, so write it 0600.
    def store_scenes(now: Time.now)
      sign_in = @sign_ins.fetch("demo")
      galette = @recipe_ids.fetch("demo.galette")
      session = {
        "clientID" => sign_in["client_id"], "accessToken" => sign_in["access_token"], "refreshToken" => sign_in["refresh_token"],
        "tokenType" => sign_in["token_type"], "scope" => sign_in["scope"], "accountID" => sign_in["userId"],
        # Foundation's default Date encoding: seconds since 2001-01-01.
        "expiresAt" => now.to_f + sign_in["expires_in"].to_i - 978_307_200, "serverOrigin" => @http.base.to_s.chomp("/")
      }
      { "session" => { "clientID" => session["clientID"], "session" => session },
        "links" => { "kitchen" => "spoonjoy://kitchen", "recipe" => "spoonjoy://recipes/#{galette}",
                     "cook" => "spoonjoy://recipes/#{galette}/cook", "cookbook" => "spoonjoy://cookbooks/#{@cookbook_ids.fetch('The Orchard')}",
                     "shopping" => "spoonjoy://shopping-list" } }
    end

    private

    def say(line)
      @out.puts(line)
    end

    def mutation_id
      "review-demo-#{SecureRandom.uuid}"
    end

    def secret(name)
      value = @env[name].to_s
      raise Error, "#{name} is not set" if value.empty?

      value
    end

    def sign_in_or_create(chef_key, chef)
      username = secret(chef["usernameEnv"])
      password = secret(chef["passwordEnv"])
      raise Error, "#{chef['usernameEnv']} is not a valid Spoonjoy username" unless username.match?(USERNAME)

      @usernames[chef_key] = username
      token = sign_in(username, password)
      unless token
        status, = @http.json(:get, "/api/v1/users/#{URI.encode_www_form_component(username)}", ok: :any)
        if status == 200
          raise Error, "#{username} exists but its password does not match #{chef['passwordEnv']}. Reset the password on spoonjoy.app or delete the account, then run again."
        end

        signup_status = @http.form("/signup?redirectTo=%2Frecipes", {
          "email" => chef["email"], "username" => username, "password" => password, "confirmPassword" => password
        })
        raise Error, "Creating #{username} failed with status #{signup_status} (is #{chef['email']} already used by another account?)" unless [302, 303].include?(signup_status)

        @changes += 1
        say "Created account #{username}"
        token = sign_in(username, password)
        raise Error, "#{username} was created but sign-in failed" unless token
      end
      @tokens[chef_key] = token
      say "Signed in as #{username}"
    end

    def sign_in(username, password)
      status, body = @http.json(:post, "/api/v1/auth/password/native",
                                body: { "emailOrUsername" => username, "password" => password }, ok: [201, 401])
      return nil unless status == 201

      @sign_ins[@usernames.key(username)] = body["data"]
      body.dig("data", "access_token")
    end

    def find_recipes(chef_key, title)
      _, body = @http.json(:get, "/api/v1/recipes?limit=50&q=#{URI.encode_www_form_component(title)}", token: @tokens[chef_key])
      Array(body.dig("data", "recipes")).select do |recipe|
        recipe["title"] == title && recipe.dig("chef", "username") == @usernames[chef_key]
      end
    end

    def ensure_recipe(chef_key, recipe)
      existing = find_recipes(chef_key, recipe["title"]).first
      if existing
        @recipe_ids["#{chef_key}.#{recipe['key']}"] = existing["id"]
        return
      end

      body = recipe.slice("title", "description", "servings").merge(
        "clientMutationId" => mutation_id,
        "steps" => recipe["steps"].map { |step| step.slice("stepTitle", "description", "duration", "ingredients") }
      )
      _, created = @http.json(:post, "/api/v1/recipes", token: @tokens[chef_key], body: body)
      @recipe_ids["#{chef_key}.#{recipe['key']}"] = created.dig("data", "recipe", "id")
      @changes += 1
      say "Created recipe #{recipe['title']} for #{@usernames[chef_key]}"
    end

    def ensure_fork(chef_key, fork)
      source_id = @recipe_ids.fetch(fork["from"])
      existing = find_recipes(chef_key, fork["title"]).find { |recipe| recipe.dig("attribution", "sourceRecipe", "id") == source_id }
      if existing
        @recipe_ids["#{chef_key}.#{fork['key']}"] = existing["id"]
        return ensure_fork_changes(chef_key, fork)
      end

      _, forked = @http.json(:post, "/api/v1/recipes/#{source_id}/fork", token: @tokens[chef_key],
                                                                        body: { "clientMutationId" => mutation_id, "title" => fork["title"] })
      @recipe_ids["#{chef_key}.#{fork['key']}"] = forked.dig("data", "recipe", "id")
      @changes += 1
      say "#{@usernames[chef_key]} forked #{fork['from']} as #{fork['title']}"
      ensure_fork_changes(chef_key, fork)
    end

    # Makes the fork's own changes to its copied steps. A fork made before it had any gets them too, so its address,
    # credit and cooks stay.
    def ensure_fork_changes(chef_key, fork)
      token = @tokens[chef_key]
      recipe_id = @recipe_ids.fetch("#{chef_key}.#{fork['key']}")
      _, detail = @http.json(:get, "/api/v1/recipes/#{recipe_id}", token: token)
      Array(fork["changes"]).each do |change|
        step = detail.dig("data", "recipe", "steps").find { |entry| entry["stepTitle"] == change["stepTitle"] }
        raise Error, "#{fork['title']} has no step called #{change['stepTitle']}" unless step

        path = "/api/v1/recipes/#{recipe_id}/steps/#{step['id']}"
        present = step["ingredients"].map { |ingredient| ingredient["name"].downcase }
        Array(change["addIngredients"]).each do |ingredient|
          next if present.include?(ingredient["name"].downcase)

          @http.json(:post, "#{path}/ingredients", token: token, body: ingredient.merge("clientMutationId" => mutation_id))
          @changes += 1
          say "Added #{ingredient['name']} to #{fork['title']}"
        end
        next if change["description"].nil? || step["description"] == change["description"]

        @http.json(:patch, path, token: token, body: { "clientMutationId" => mutation_id, "description" => change["description"] })
        @changes += 1
        say "Changed #{change['stepTitle']} in #{fork['title']}"
      end
    end

    def ensure_cookbook(chef_key, cookbook)
      token = @tokens[chef_key]
      _, list = @http.json(:get, "/api/v1/cookbooks?limit=50&q=#{URI.encode_www_form_component(cookbook['title'])}", token: token)
      found = Array(list.dig("data", "cookbooks")).find do |entry|
        entry["title"] == cookbook["title"] && entry.dig("chef", "username") == @usernames[chef_key]
      end
      if found
        id = found["id"]
        _, detail = @http.json(:get, "/api/v1/cookbooks/#{id}", token: token)
        present = Array(detail.dig("data", "cookbook", "recipes")).map { |recipe| recipe["id"] }
      else
        _, created = @http.json(:post, "/api/v1/cookbooks", token: token, body: { "clientMutationId" => mutation_id, "title" => cookbook["title"] })
        id = created.dig("data", "cookbook", "id")
        present = []
        @changes += 1
        say "Created cookbook #{cookbook['title']}"
      end
      @cookbook_ids[cookbook["title"]] = id
      cookbook["recipes"].each do |key|
        recipe_id = @recipe_ids.fetch("#{chef_key}.#{key}")
        next if present.include?(recipe_id)

        @http.json(:post, "/api/v1/cookbooks/#{id}/recipes/#{recipe_id}", token: token, body: { "clientMutationId" => mutation_id })
        @changes += 1
        say "Added #{key} to #{cookbook['title']}"
      end
    end

    def shopping_items(token)
      _, body = @http.json(:get, "/api/v1/shopping-list", token: token)
      Array(body.dig("data", "shoppingList", "items"))
    end

    def item_name(item)
      (item["name"] || item.dig("ingredient", "name")).to_s.downcase
    end

    # Makes the list exactly the seed: App Review and earlier store runs add recipes to it, and a 25-item list with
    # repeats made a poor App Store shot (Store scenes run 45766699742).
    def ensure_shopping_list(chef_key, wanted)
      token = @tokens[chef_key]
      # One item per seeded entry, with the seed's quantity and unit; the add step below re-creates any it removes.
      kept = []
      shopping_items(token).each do |item|
        entry = wanted.find do |candidate|
          candidate["name"].downcase == item_name(item) && candidate["quantity"].to_f == item["quantity"].to_f &&
            candidate["unit"].to_s == item["unit"].to_s
        end
        if entry && !kept.include?(item_name(item))
          kept << item_name(item)
          next
        end

        @http.json(:delete, "/api/v1/shopping-list/items/#{item['id']}", token: token, body: { "clientMutationId" => mutation_id })
        @changes += 1
        say "Removed #{item_name(item)} from the shopping list"
      end
      items = shopping_items(token)
      wanted.each do |entry|
        next if items.any? { |item| item_name(item) == entry["name"].downcase }

        @http.json(:post, "/api/v1/shopping-list/items", token: token, body: {
          "clientMutationId" => mutation_id, "name" => entry["name"], "quantity" => entry["quantity"], "unit" => entry["unit"]
        })
        @changes += 1
        say "Added #{entry['name']} to the shopping list"
      end
      items = shopping_items(token)
      wanted.each do |entry|
        item = items.find { |candidate| item_name(candidate) == entry["name"].downcase }
        next if item.nil? || item["checked"] == entry["checked"]

        @http.json(:patch, "/api/v1/shopping-list/items/#{item['id']}", token: token,
                                                                      body: { "clientMutationId" => mutation_id, "checked" => entry["checked"] })
        @changes += 1
        say "Marked #{entry['name']} #{entry['checked'] ? 'checked' : 'unchecked'}"
      end
    end

    def covers(chef_key, recipe_id)
      _, body = @http.json(:get, "/api/v1/recipes/#{recipe_id}/covers?limit=50", token: @tokens[chef_key])
      body["data"] || {}
    end

    # A recipe with an active cover is left alone; otherwise its checked-in photo is uploaded as is (no AI
    # restyle) and switched on, so a run needs no image-generation provider and reruns never pile up covers.
    def ensure_cover(chef_key, recipe)
      recipe_id = @recipe_ids.fetch("#{chef_key}.#{recipe['key']}")
      return if covers(chef_key, recipe_id)["activeCover"]

      @http.upload("/api/v1/recipes/#{recipe_id}/image", token: @tokens[chef_key], file: ReviewDemoKitchen.cover_photo_path(recipe),
                                                         fields: { "clientMutationId" => mutation_id, "generateEditorial" => false, "activateWhenReady" => true })
      @changes += 1
      say "Uploaded the cover photo for #{recipe['title']}"
    end

    # Store shots open cook mode, which leaves the recipe under Cooking now in the kitchen. A recipe leaves Cooking now
    # when a write takes its checked count from some to none (spoonjoy-v2 docs/api.md), so check one ingredient and
    # uncheck it.
    def clear_cooking_now(chef_key)
      token = @tokens[chef_key]
      _, now = @http.json(:get, "/api/v1/cooking-now", token: token)
      Array(now.dig("data", "recipes")).each do |entry|
        id = entry.dig("recipe", "id")
        _, detail = @http.json(:get, "/api/v1/recipes/#{id}", token: token)
        ingredient = Array(detail.dig("data", "recipe", "steps")).flat_map { |step| Array(step["ingredients"]) }.first

        raise Error, "#{entry.dig('recipe', 'title')} is under Cooking now but has no ingredient to check" unless ingredient

        _, session = @http.json(:get, "/api/cook-sessions/#{id}", token: token)
        state = session["state"] or raise Error, "#{entry.dig('recipe', 'title')} is under Cooking now with no cook session"
        # The checked count is ingredients plus step outputs, so both go empty on the second write.
        [[ingredient["id"]], []].each do |checked|
          _, written = @http.json(:patch, "/api/cook-sessions/#{id}", token: token, body: {
            "attemptId" => state["attemptId"], "expectedRevision" => state["revision"], "mutationId" => mutation_id,
            "changes" => { "checkedIngredientIds" => checked, "checkedStepOutputIds" => [] }
          })
          state = written["state"]
        end
        _, after = @http.json(:get, "/api/v1/cooking-now", token: token)
        if Array(after.dig("data", "recipes")).any? { |left| left.dig("recipe", "id") == id }
          raise Error, "#{entry.dig('recipe', 'title')} is still under Cooking now after clearing its progress"
        end
        @changes += 1
        say "Cleared #{entry.dig('recipe', 'title')} from Cooking now"
      end
    end

    def ensure_cook(cook)
      recipe_id = @recipe_ids.fetch(cook["recipe"])
      username = @usernames.fetch(cook["by"])
      _, list = @http.json(:get, "/api/v1/recipes/#{recipe_id}/spoons?limit=50", token: @tokens[cook["by"]])
      done = Array(list.dig("data", "spoons")).any? { |spoon| spoon.dig("chef", "username") == username && spoon["note"] == cook["note"] }
      return if done

      @http.json(:post, "/api/v1/recipes/#{recipe_id}/spoons", token: @tokens[cook["by"]], body: {
        "clientMutationId" => mutation_id, "note" => cook["note"], "nextTime" => cook["nextTime"]
      })
      @changes += 1
      say "#{username} logged a cook of #{cook['recipe']}"
    end
  end
end
