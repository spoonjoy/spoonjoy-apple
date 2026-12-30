# frozen_string_literal: true

require "cgi"
require "fileutils"
require "json"

# Builds the web/native parity contact sheet: each canonical screen, on each device, in each scheme, with the web
# shot (spoonjoy-v2's parity.desktop.journey.ts) beside the native one (ParityJourneys and DuoCanonicalScreensJourney). Shots
# are named parity-<screen>-<device>-<scheme>.png on both sides. A side with no shot gets a grey panel, labelled in
# index.html, so a gap is visible on the sheet instead of a pair silently disappearing.
module ParitySheet
  # recipe-checked is the recipe with an ingredient checked; cook-finish is cook mode's last step with its Finish in view
  # (#276); search is Search for "lemon"; second-window is a recipe opened in a window of its own (iPad); recipes and
  # plan are the Recipes and Plan tabs' pages; tags and households are the web's Tags and Households pages; recipe-edit
  # is the recipe's editor and settings the account's settings; everyone-recipes, saved-recipes and chefs are the other
  # pages the web's desktop bar links to (Recipes, Saved and Chefs).
  SCREENS = %w[
    kitchen recipe recipe-checked cook-step cook-finish shopping cookbooks cookbook chef search sign-in kitchen-empty
    sheet-add-to-list second-window cook-checked cook-next cook-back recipes plan tags households recipe-edit settings
    everyone-recipes saved-recipes chefs
  ].freeze
  # ipad-landscape is the iPad turned on its side, shot by ParityJourneys right after each portrait iPad shot.
  DEVICES = %w[iphone duo-open ipad ipad-landscape desktop].freeze
  SCHEMES = %w[light dark].freeze
  # The native outer display is off while the Duo is open, so a native open-Duo shot only counts from the inner display.
  # The web has one viewport, so its open-Duo shots are plain.
  INNER_DEVICES = %w[duo-open].freeze
  # Screens shot on some devices only: the cook journey both apps walk on matched screens (check both of step 1's
  # ingredients, so its timer starts; turn to step 2; turn back), on the iPhone so far. Other devices have no slot.
  SCREEN_DEVICES = {
    "cook-checked" => %w[iphone],
    "cook-next" => %w[iphone],
    "cook-back" => %w[iphone]
  }.freeze
  # Known gaps, each a kind and the reason the sheet shows instead of "not captured". A [side, screen, device] key is
  # the most specific and wins.
  #   :platform  the screen has no counterpart on that side, for a reason of the platform itself (Apple's Reminders,
  #              app windows): the pair can never be complete, and that is right.
  #   :capture   the screen exists on that side but this capture doesn't shoot it yet: debt, which the sheet counts.
  #   :product   that side lacks what the screen shows, a product gap its issue tracks: no capture can close it, so
  #              the sheet counts it apart from capture debt.
  # A slot missing a side with no entry here is a regression, and so is an entry whose side now has its shot (the gap
  # closed: remove the entry so it stays closed). `strict_failures` reports both.
  GAPS = {
    ["web", "second-window"] => [:platform, "Web opens pages in browser tabs, not app windows"],
    ["native", "second-window", "iphone"] => [:platform, "An iPhone shows one window"],
    ["native", "second-window", "ipad-landscape"] => [:capture, "Shot upright only"],
    ["native", "second-window", "duo-open"] => [:capture, "Duo windows are in DuoJourney (11-two-windows)"],
    ["native", "recipes"] => [:capture, "ParityJourneys doesn't open the Recipes tab yet"],
    ["native", "tags"] => [:product, "The app has no tags, categories or tools yet (spoonjoy/spoonjoy-apple#591)"],
    ["native", "households"] => [:product, "The app has no households yet (spoonjoy/spoonjoy-apple#538)"],
    ["native", "recipe-edit"] => [:capture, "ParityJourneys doesn't open the recipe editor yet"],
    ["native", "settings"] => [:capture, "ParityJourneys doesn't open Settings yet"],
    ["native", "everyone-recipes"] => [:capture, "ParityJourneys doesn't open Everyone's recipes yet"],
    ["native", "saved-recipes"] => [:capture, "ParityJourneys doesn't open Saved yet"],
    ["native", "chefs"] => [:capture, "ParityJourneys doesn't open Chefs yet"],
    ["web", "sheet-add-to-list"] => [:platform, "The Apple Reminders list picker; the web adds to the Spoonjoy list in one tap"],
    ["native", "desktop"] => [:capture, "Mac capture comes with the Mac store frames (Task 10)"]
  }.freeze
  # Pixels per point for each side's shots: the web capture's deviceScaleFactor (parity.desktop.journey.ts), and the
  # simulators' screens (3x iPhone and the Duo's inner display, 2x iPad). A pair is only comparable when both sides
  # show the screen at the same size in points.
  SCALES = {
    "web" => { "iphone" => 2, "duo-open" => 2, "ipad" => 2, "ipad-landscape" => 2, "desktop" => 1 },
    "native" => { "iphone" => 3, "duo-open" => 3, "ipad" => 2, "ipad-landscape" => 2, "desktop" => 2 }
  }.freeze
  TALLY_LABELS = { platform: "platform-only", product: "product gaps", capture: "known capture gaps", missing: "missing with no reason" }.freeze
  PANEL_SIZE = "900x1200"
  SHOT_HEIGHT = "x1200"
  WEB_SHOTS_ARTIFACT = "parity-shots"

  NAME = /\Aparity-(?<screen>.+)-(?<device>#{DEVICES.join("|")})-(?<scheme>#{SCHEMES.join("|")})(?<inner>-inner)?(?:_\d+_[0-9A-Fa-f-]+)?\.png\z/

  Pair = Struct.new(:screen, :device, :scheme, :web, :native) do
    def key
      "#{screen}-#{device}-#{scheme}"
    end

    def complete?
      !web.nil? && !native.nil?
    end

    def file_name
      "#{key}.jpg"
    end
  end

  module_function

  # The spoonjoy-v2 Journeys run whose parity shots the sheet pairs: for the newest main commit that has one, its
  # passing run that carries them. A commit the merge queue tested skips Journeys on its push to main, so its shots
  # are on the queue's run. `runs_for` gives a commit's passing run ids; `artifacts_for` a run's unexpired artifacts.
  def web_shots_run(main_shas, runs_for, artifacts_for)
    main_shas.each do |sha|
      run = runs_for.call(sha).find { |id| artifacts_for.call(id).include?(WEB_SHOTS_ARTIFACT) }
      return run if run
    end
    nil
  end

  def canonical_keys
    slots.map { |parts| parts.join("-") }
  end

  # Every [screen, device, scheme] the sheet pairs.
  def slots
    SCREENS.product(DEVICES, SCHEMES).select { |screen, device, _| SCREEN_DEVICES.fetch(screen, DEVICES).include?(device) }
  end

  # [key, :plain | :inner] for a parity shot's file name, or nil for anything else.
  def shot_key(name)
    match = NAME.match(File.basename(name))
    return nil unless match && SCREENS.include?(match[:screen])

    ["#{match[:screen]}-#{match[:device]}-#{match[:scheme]}", match[:inner] ? :inner : :plain]
  end

  # Why a strict sheet fails on the web's shots: a screen they are named for that SCREENS doesn't list. shot_key drops
  # those shots, so a page the web starts shooting would pair with nothing and the sheet would say nothing.
  def unlisted_web_screens(paths)
    screens = paths.map { |path| NAME.match(File.basename(path)) }.compact.map { |match| match[:screen] }
    (screens.uniq - SCREENS).sort.map do |screen|
      "#{screen}: the web shoots it, but SCREENS doesn't list it, so its shots pair with nothing " \
        "(list it, with a GAPS entry for a side the app lacks)"
    end
  end

  # { key => path } from shot paths. On the native side only the inner display counts for the open Duo; everywhere
  # else, and on the web side always, only the plain shot counts.
  def index(paths, side: :native)
    select(paths.map { |path| [File.basename(path), path] }, side: side)
  end

  # { key => path } from an `xcrun xcresulttool export attachments` folder, whose manifest.json maps each exported
  # file to the attachment's name plus "_<index>_<UUID>".
  def index_export(dir)
    manifest = JSON.parse(File.read(File.join(dir, "manifest.json")))
    entries = manifest.flat_map { |test| test.fetch("attachments", []) }.map do |attachment|
      [attachment.fetch("suggestedHumanReadableName"), File.join(dir, attachment.fetch("exportedFileName"))]
    end
    select(entries)
  end

  def select(entries, side: :native)
    raise ArgumentError, "side must be :web or :native" unless %i[web native].include?(side)

    entries.each_with_object({}) do |(name, path), found|
      key, kind = shot_key(name)
      next unless key

      wanted = side == :native && inner?(key) ? :inner : :plain
      found[key] = path if kind == wanted
    end
  end

  def inner?(key)
    INNER_DEVICES.any? { |device| key.include?("-#{device}-") }
  end

  # The file name `index` reads back as `key`.
  def shot_file_name(key)
    inner?(key) ? "parity-#{key}-inner.png" : "parity-#{key}.png"
  end

  # Keys of the light shots in `index` whose dark shot is missing or byte-identical: the scheme never switched.
  def unswitched_schemes(index)
    index.keys.select { |key| key.end_with?("-light") }.sort.select do |light|
      dark = index[light.sub(/-light\z/, "-dark")]
      dark.nil? || FileUtils.compare_file(index[light], dark)
    end
  end

  # Why the shots in `index` cannot be trusted as a light/dark pair, or nil when every light shot has a distinct dark one.
  def scheme_failure(index)
    unswitched = unswitched_schemes(index)
    return nil if unswitched.empty?

    "dark shot missing or identical to light, so the scheme never switched: #{unswitched.join(", ")}"
  end

  # Copies each shot of `index` into `dir` under its canonical name, for the parity-shots artifact. Returns the copies.
  def collect(index, dir)
    FileUtils.mkdir_p(dir)
    index.sort.map do |key, path|
      destination = File.join(dir, shot_file_name(key))
      FileUtils.cp(path, destination)
      destination
    end
  end

  def pairs(web:, native:)
    slots.map do |screen, device, scheme|
      key = "#{screen}-#{device}-#{scheme}"
      Pair.new(screen, device, scheme, web[key], native[key])
    end
  end

  # The [kind, reason] GAPS gives a side's missing shot, or nil when the gap is not known.
  def gap(side, screen, device = nil)
    GAPS[[side, screen, device]] || GAPS[[side, screen]] || GAPS[[side, device]]
  end

  def gap_label(side, screen, device = nil)
    "#{side}: #{gap(side, screen, device)&.last || "not captured"}"
  end

  # What a slot is: :complete with both shots; :platform when a side can never have one; :product when a side lacks the
  # screen until its issue ships; :capture when a side's shot is known debt; :missing when a side has no shot and no
  # known reason.
  def classify(pair)
    return :complete if pair.complete?

    kinds = { "web" => pair.web, "native" => pair.native }.reject { |_, shot| shot }.keys.map do |side|
      gap(side, pair.screen, pair.device)&.first || :missing
    end
    %i[missing product capture platform].find { |kind| kinds.include?(kind) }
  end

  # { kind => count } over every slot, in a fixed order.
  def tally(pairs)
    counts = Hash.new(0)
    pairs.each { |pair| counts[classify(pair)] += 1 }
    %i[complete platform product capture missing].map { |kind| [kind, counts[kind]] }.to_h
  end

  # [width, height] of a PNG in pixels, from its IHDR chunk.
  def png_size(path)
    header = File.binread(path, 24)
    raise ArgumentError, "#{path} is not a PNG" unless header&.start_with?("\x89PNG".b)

    header[16, 8].unpack("NN")
  end

  # A shot's size in points, shorter side first: a turned iPad's shot is portrait pixels with an orientation tag.
  def points(side, device, path)
    scale = SCALES.fetch(side).fetch(device)
    png_size(path).map { |pixels| (pixels.to_f / scale).round }.sort
  end

  # Complete pairs whose two shots are not the same size in points: different devices, so their geometry can't be
  # compared until one capture matches the other.
  def device_mismatches(pairs)
    pairs.select(&:complete?).map do |pair|
      web = points("web", pair.device, pair.web)
      native = points("native", pair.device, pair.native)
      next if web == native

      "#{pair.key}: the web shot is #{web.join("x")} points and the native one #{native.join("x")}; " \
        "match the capture devices before comparing them"
    end.compact
  end

  # Why a strict sheet fails: a side missing with no known reason, and a known gap whose side now has its shot.
  def strict_failures(pairs)
    missing = pairs.flat_map do |pair|
      { "web" => pair.web, "native" => pair.native }.select { |side, shot| shot.nil? && gap(side, pair.screen, pair.device).nil? }
        .keys.map { |side| "#{pair.key}: no #{side} shot, and no known reason (add the capture, or a GAPS entry)" }
    end
    stale = GAPS.keys.flat_map do |side, screen_or_device, device|
      pairs.select do |pair|
        shot = side == "web" ? pair.web : pair.native
        matches = device ? pair.screen == screen_or_device && pair.device == device : [pair.screen, pair.device].include?(screen_or_device)
        matches && shot && gap(side, pair.screen, pair.device) == GAPS[[side, screen_or_device, device].compact]
      end.map { |pair| "#{pair.key}: has a #{side} shot, but GAPS still lists it (#{GAPS[[side, screen_or_device, device].compact].last}); remove the entry" }
    end
    missing + stale.uniq
  end

  # The `magick` argv that sets web (left) beside native (right), each scaled to one height, with a plain grey panel
  # for a missing side. It draws no text, because ImageMagick without Freetype or Ghostscript cannot; index.html labels
  # every pair and every gap.
  def compose_command(pair, output)
    ["magick", "-background", "white", *side(pair.web), *side(pair.native), "+append", "-quality", "85", output]
  end

  # -auto-orient first: a turned iPad's shot is portrait pixels with an orientation tag, which -resize ignores.
  def side(path)
    return ["(", path, "-auto-orient", "-resize", SHOT_HEIGHT, ")"] if path

    ["(", "-size", PANEL_SIZE, "xc:#d9d9d9", ")"]
  end

  def index_html(pairs, title:)
    complete = pairs.count(&:complete?)
    figures = pairs.map do |pair|
      state = pair.complete? ? "both sides" : "#{TALLY_LABELS.fetch(classify(pair))}: " + [pair.web ? nil : gap_label("web", pair.screen, pair.device), pair.native ? nil : gap_label("native", pair.screen, pair.device)].compact.join("; ")
      <<~HTML
        <figure id="#{h(pair.key)}"><a href="#{h(pair.file_name)}"><img loading="lazy" src="#{h(pair.file_name)}" alt="#{h(pair.key)}"></a><figcaption>#{h(pair.key)} · #{h(state)}</figcaption></figure>
      HTML
    end
    <<~HTML
      <!doctype html>
      <html lang="en">
      <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <title>#{h(title)}</title>
      <style>
      body { font: 14px -apple-system, system-ui, sans-serif; margin: 16px; background: #fff; color: #111; }
      main { display: grid; grid-template-columns: repeat(auto-fill, minmax(320px, 1fr)); gap: 16px; }
      img { width: 100%; height: auto; border: 1px solid #ddd; }
      figure { margin: 0; }
      </style>
      </head>
      <body>
      <h1>#{h(title)}</h1>
      <p>#{complete} of #{pairs.size} pairs complete. Web on the left, native on the right.</p>
      <p>#{tally(pairs).reject { |kind, _| kind == :complete }.map { |kind, count| "#{count} #{TALLY_LABELS.fetch(kind)}" }.join(", ")}.</p>
      <main>
      #{figures.join}</main>
      </body>
      </html>
    HTML
  end

  def h(text)
    CGI.escapeHTML(text.to_s)
  end
end
