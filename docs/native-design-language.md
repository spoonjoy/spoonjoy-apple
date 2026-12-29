# Spoonjoy Native Apple Design Language

Status: native design brief for iOS 27 and macOS 27, as of release 1.2.

## Source Language

Spoonjoy's product language is **The Kitchen Table**: quiet bone paper, charcoal ink, restrained brass/tomato/herb accents, editorial food photography, cookbook margins, provenance, indexes, receipt-like lists, and cooking instructions that work under kitchen conditions.

**Same look as web, platform behaviour.** A screenshot of any Spoonjoy screen on web and on an Apple device, side by side, should look like the same book: the same three typefaces, the same palette, the same eyebrows, section headers, ingredient rows, covers and cook-step page. What differs is only what the platform owns (see "Same Look, Platform Behaviour (1.2)"): on Apple, navigation, Liquid Glass controls, system sheets, haptics, Dynamic Type, the Dynamic Island and Siri.

Source pin: this brief mirrors `spoonjoy/spoonjoy-v2` `docs/design-language.md` on `main` at SHA-256 `3e7cd48db32e9453fef9bd6566b83a7c84454d88e6d9feaaf311e49baeecbb5c` (spoonjoy-v2 commit `5647a350`). A changed source hash means the native brief and contract must be intentionally reviewed together.

## Invariants To Preserve

- **Food leads.** Every primary surface needs a dominant recipe, cookbook, shopping, or cooking object.
- **No default cards.** Cards are allowed only for real recipe covers, cookbook covers, shopping receipts/lists, modal sheets, notifications, and toasts.
- **No section cards.** Page sections are spreads, shelves, bands, indexes, lists, receipts, or forms; they are not decorative cards inside pages.
- **No equal-weight grids as the primary experience.** A grid can be an index, but a lead object, spread, shelf, or receipt structure must define the page.
- **Cookbook hierarchy beats dashboard equality.** Prefer a lead object plus index, shelf, spread, or receipt over equal card grids.
- **Object-specific surfaces.** Recipes, cookbooks, shopping lists, cook logs, and settings should not all share the same container grammar.
- **Rounded corners are semantic.** Use 0 pt for page edges, rows, dividers, and dense image masks; 4 pt for cookbook covers, thumbnails, and small media; 8 pt for panels, modals, dense objects, and list containers; 999 pt only for pills, avatars, toggles, and true controls.
- **Role-bound color.** Bone is page and paper; Charcoal is text, primary controls, and structural lines; Brass is selection, provenance, warmth, and editorial emphasis; Tomato is destructive or high-intent creation; Herb is cooked, success, or origin-cook state; Photo overlay appears only on photography.
- **Typography has jobs.** Display serif is for recipe names, cookbook titles, and major page titles; Body serif is for descriptions, notes, and instructions; Condensed UI sans is for navigation, metadata, labels, and compact controls.
- **Kitchen-safe interaction.** Use large targets, high contrast, stable layouts, Dynamic Type, VoiceOver, reduced motion, and no tiny clusters in primary cooking/shopping flows.

## Native Elements That Should Take Over

- `NavigationStack` and `NavigationSplitView` for structure.
- Native toolbars instead of custom web nav shells.
- `TabView` and contextual `safeAreaInset` actions instead of recreating the web phone tab bar.
- `List`, `Section`, `DisclosureGroup`, `swipeActions`, and `EditMode` for dense lists.
- `sheet`, `confirmationDialog`, and `ShareLink` for modal and share behavior.
- `PhotosPicker`, camera capture, OCR, barcode scanning, and visual intelligence for recipe and grocery capture.
- `.searchable`, Spotlight indexing, and App Intents for system-level retrieval/actions.
- `Stepper`, `Toggle`, `ProgressView`, and native pickers where they improve trust and accessibility.

## SwiftUI Component Translation

- `CookbookPage` -> branded `NavigationStack`/`ScrollView` background and content margins.
- `KitchenMasthead` -> web's identity header: avatar, brass handle, "My Kitchen" and the counts line; the toolbar carries the actions.
- `RecipeLead` -> editorial `AsyncImage` feature with title, provenance, and primary actions.
- `RecipeIndex` -> thumbnail `List` rows with `NavigationLink` and native search scopes.
- `CookbookShelf` -> horizontal `ScrollView` of 3:4 cookbook cover objects.
- `ReceiptList` / shopping list -> grouped `List` with large check controls, aisle/source sections, and stable ordering.
- Cook mode -> full-screen pager or focused step surface with persisted progress, duration cues, native system timer handoff, large text, and hands-free affordances.

## Main Kitchen Navigation

The native app mirrors the web kitchen drawer model while using platform navigation:

- `Kitchen` -> `/`
- `My Recipes` -> `/my-recipes`
- `Everyone` -> `/recipes`, the Recipes tab's switch to everyone's public recipes
- `Saved Recipes` -> `/saved-recipes`
- `Cookbooks` -> `/cookbooks`
- `Plan` -> `/plan`
- `Shopping List` -> `/shopping-list`
- `Chefs` -> `/chefs`
- `Kitchen Search` -> `/search`

On compact iPhone, the compact iPhone tabs are exactly `Kitchen`, `Recipes`, `Plan`, and `Shopping`, plus Search as the tab bar's search tab (`Tab(role: .search)`), which iOS draws as a separate circle beside the tab capsule. The native `.searchable` field and its scopes sit on the `TabView` itself with `.tabViewSearchActivation(.searchTabSelection)`, so selecting Search opens the field at the bottom above the keyboard. A Search tab that already holds a query (opened from a link or Siri's Search Spoonjoy, or left on a search) shows that query's results with the keyboard down instead, as the website does, and the regular-width Search page does the same; tapping the field brings the keyboard up. Each tab owns its own `NavigationStack`: tab roots use large titles, deeper pages push onto the tab they were opened from with the native back button and swipe-back, and switching tabs keeps every tab's stack. The tab bar minimizes on scroll. `Recipes` switches between Mine, Saved, Everyone and Cookbooks with a segmented picker, and comes back on the one last chosen; Everyone lists the public recipes the website's Recipes page lists (`GET /api/v1/recipes`), searched on the server. The server returns only its most recent recipes, so Everyone shows "Recent recipes from every kitchen" and never a total count. Spoonjoy has no recipe form. Add a recipe is always one tap away: a `plus` button in the Kitchen and Recipes toolbars, an Add a recipe row in the regular-width sidebar, Add a recipe on Shopping, and ⌘N on the Mac (New Window moves to ⇧⌘N). Each opens the Add a recipe sheet (`AddRecipeSheet`), which teaches the ways in (Siri, Claude, copying a link from Safari) and takes a pasted link that becomes a capture draft in Imports. Shopping's Add from recipe opens the cook's own recipes in a sheet over the list (`ShoppingRecipePicker`); picking one adds its ingredients and closes it. A `/recipes/new` route opens the same sheet over the page it came from. An empty kitchen leads with an Add a recipe and Import hero. Every Kitchen opens, as web's does, on the chef's identity header (`KitchenMasthead`): the chef's rounded-square photo, the brass @handle, "My Kitchen" at display size and a serif "2 recipes and 2 cookbooks" line; the bar keeps its buttons and drops its title. With recipes, the recipe on the counter follows as a rounded card (`RecipeLead`), with its photo or initial tile, and the label reads "On the counter · step N of M" with Keep cooking while a cook is in progress. The counter holds the unfinished cook touched last, else the recipe changed last, as on the web (`KitchenPageLayout`, held to spoonjoy-v2's kitchen counter contract). "Your recipes" (`RecipeIndexRow`, shared with the Recipes tab) lists the others, newest update first, and the Cookbook shelf follows. Cook together (`CookTogetherSection`) follows the masthead: the households the chef is in, or Start a household, which unfolds a name field in place. It is hidden until the households were read, and on a server without them. A household's page (`HouseholdView`, pushed on the Kitchen) holds its lists, people, invites, name and leaving, in that order, and shows invites and the name to owners only. It asks before deleting, removing or leaving, under what was pressed, and says what went wrong there too: no alert, sheet or menu. The sidebar's selected row is brass, and usernames are shown exactly as written. The Kitchen root's toolbar opens Add a recipe, the Import queue, Chefs, and Settings (the account button); Chefs also stays in the regular-width sidebar. Cook mode covers the tabs full screen.

Cookbooks gave its tab to Plan because an iPhone's tab bar holds five: a sixth goes under More, on the smallest iPhone and the largest alike, and a week you look at every day is worth more there than a shelf you change now and then. So Cookbooks stays one tap away in two places, See all on the Kitchen's cookbook shelf and Cookbooks in the Recipes picker. Links, Siri, widgets, Spotlight and a place restored from before all open it there, with the way back a cookbook always had. The regular-width sidebar has room, so it keeps Cookbooks and lists Plan between it and Shopping List.

Saved Recipes are the recipes the current chef kept in Saved or in one of their cookbooks, last saved first, read from `GET /api/v1/saved-recipes` as the website's Saved page lists them, with the changes still waiting on this device. Until that list first arrives, they are the recipes this device knows are in the chef's own cookbooks, with no count; an empty page says it is loading while a sync is asking for the list, and otherwise that the list hasn't loaded, because a recipe can be kept in Saved and in no cookbook. Against a self-hosted server that lacks the route, the cookbooks are the whole list, counted once every recipe in them is known. "No saved recipes yet" appears only when nothing is saved. My Recipes means authored by the current chef, not every recipe they saved.

A cookbook page opened from the saved copy lists the recipes this device knows are in it: from Saved when that list is known, otherwise those that name the cookbook. When the cookbook's count is higher, Contents says how many recipes haven't loaded, or that none have, once the live copy can't be read. "No recipes yet" appears only when the count is 0.

Tags, categories and tools are the cook's own filing, as on the web, and only they see it. Organize, in your own recipe's More menu, is the one place to set them; the recipe page shows them as one quiet line. My Recipes' Filter keeps recipes that have a name or leaves out ones that do, together with the search text, and the line under the title says what is filtered. Neither shows until the app has read the cook's names once.

The route matrix covers `kitchen`, `recipes`, `saved-recipes`, `cookbooks`, `plan`, `shopping-list`, `chefs`, and `search` for this navigation model.

## Plan

`Plan` (`MealPlanView`) is a week, Monday to Sunday, as web's `/plan` is: each day is a heading with its meals in the order they are eaten and one `+` that plans another. It has one main button, which puts the week's coming meals on the shopping list and says how many. Once they were added, or wait for a connection to go, that place says so and offers Open the list instead, so nobody adds them twice.

- **Today is at the top.** On a page one column wide, this week's days gone by fold away under Earlier this week. At least 760 pt wide, the whole week shows in two columns, except at accessibility text sizes, which keep one.
- **A meal has one door for each thing.** Tapping a recipe opens it at the servings it was planned for, and Back returns to the week. Move and Remove are in the meal's More menu, and in the same menu on a long press or right click. A cook already under way keeps its own amounts, and the recipe page offers the planned ones in one tap.
- **It works without a connection.** A change shows at once and is sent later. A week this device has never read says Connect to see this week, and can still be planned.
- **It says what happened, once.** A meal planned for a week that isn't on screen gets a line at the foot of the page; one that is on screen is its own answer, and VoiceOver hears both. If the server refuses a change, its own sentence appears on the page.
- **Left out on purpose:** a month view, drag and drop, swipe actions and an illustration for an empty week. Each would be a second way to do a job the page already does in one tap.

## iPhone Duo Inner Screen

The iPhone Duo opens like a passport: a compact outer screen and a regular-width inner screen with a vertical fold down the middle. Open, the phone becomes the cookbook. The layout comes from size classes and the container's shape, so the same code serves the iPad, a wide iPad window and the Duo; compact iPhone is unchanged.

- **A recipe is a two-page spread.** When the container is regular width, landscape and at least 900 pt wide, `RecipeDetailView` lays the recipe open across two pages (`BookSpreadLayout`, drawn by `KitchenTableSpread`). The left page holds the title, cover, the meta row with its inline serves control, the actions and every ingredient, grouped under the step that uses it as a cookbook-style subhead, with earlier-step outputs in the group. The right page holds the method: large serif step numerals, steps in body serif, duration cues, then `Cooks`. The two pages scroll on their own. Tapping a step highlights its ingredient group on the left page (brass rule and wash, the selection color) and scrolls it into view; tapping a group's subhead brings its step into view on the right. An iPad held upright and at least 760 pt wide opens the same spread (`allowsTallSpread`), and the library sidebar steps aside for it as in landscape, so the recipe never sits as one narrow column in the middle of a big screen; the open Duo held tall, narrow windows and the Mac keep the single scrolling page. On a page at least 560 pt wide the cover grows to about the photo's landscape shape (`BookSpreadLayout.coverHeight`), up to 420 pt; narrower pages (the Duo's, the upright iPad's) keep 220 pt.
- **Cook mode uses the spread too.** The left page gathers what the current step needs as a large-check checklist with the recipe's progress; the right page is the step itself in large serif type with its duration cue and native timer. Back step and Close sit at the outer corner of the left page and Mark done and Next step at the outer corner of the right page, like turning a page, so no control sits near the fold.
- **Cook mode fills the iPad.** On an iPad, a cook page bigger than a phone's (`CookCanvas`, 480 x 700 pt reference) sets the step's type up to 1.5 times larger with the room, and its checklist and timer up to three Dynamic Type steps, so the step reads from across the kitchen. An upright page at least 820 pt wide and 700 pt tall puts the step and its timer on the left and what the step needs on the right (about a third of the page), centred down the page, instead of a small step at the top and its checks at the foot. The landscape spread's pages grow the same way. Every iPhone, the open Duo in every posture, the Mac and accessibility text sizes keep the reference layout.
- **A gutter, not a hairline.** Pages get a 28 pt outer margin and a 40 pt inner margin so text and tap targets stay clear of the fold. A soft fold shadow (`KitchenTableTheme.foldShadow`) follows the hinge: one gradient, darkest at the fold and gone `BookSpreadLayout.gutterShadowWidth` into each page, never a flat band. There is no paper texture.
- **The page turns.** In cook mode's spread, a swipe or a drag on the right-hand page turns to the next or previous step with a page curl: the page lifts off its spine and a fold shadow sweeps across it. VoiceOver gets Next and Previous step actions. Reduce Motion turns the curl into a crossfade of the step page. At accessibility text sizes the controls under each page stack instead of shrinking, so neither page grows past the screen or into the gutter; past AX3 they stop growing, so every label stays whole, while the step text keeps growing. On the last step Finish cooking takes Next's place in the page's corner. Only Finish cooking ends a cook; Mark done on the last step does not. Each of the cook's devices takes the recipe off Cooking now as it syncs, except for a cook another device has carried on with since. Opening the recipe's cook mode again starts at the first step with nothing checked, at the same scale. Until cook mode closes, turning back a step, or Keep cooking in More, carries on with the cook instead.
- **The library sidebar is a table of contents.** On regular width the `NavigationSplitView` sidebar lists the kitchen's sections, with the chef's own cookbooks listed under `Cookbooks` in a disclosure group (`LibrarySidebar`), then Chefs, Imports and Settings under More. On iOS the sidebar steps aside (`.detailOnly`) for every page opened from another, so a swipe from the screen's left edge goes back, and for a recipe that opens as a spread, so its gutter lands on the fold. The sidebar button brings the library back until the next page opens; going back to where you started puts the sidebar as it was. We keep `NavigationSplitView` instead of `TabView` with `.sidebarAdaptable` because a `TabView` sidebar cannot be collapsed from code, and the spread needs that to put its gutter on the fold; the split view is also the path macOS already shares.
- **The Cookbooks shelf fills a wide iPad page.** On a regular-width iPad the shelf takes the Kitchen's 1,120 pt page and sets covers 200 to 300 pt wide, four to a row on the 13" iPad held sideways or with the sidebar hidden, three upright beside the sidebar; phones, the Duo, the Mac and iPad Split View at compact width keep the 860 pt page and 148 to 220 pt covers.
- **Shopping shows where the list came from.** On regular width at least 740 pt wide, the shopping list sits beside a "For these recipes" pane, with the fold's gutter between them on an open Duo: the recipes whose ingredients are on the list, matched by name (`ShoppingRecipeSources`), each with what is left to buy. Items do not record their recipe, so the pane only claims exact name matches after folding case, accents, punctuation and simple plurals. On an iPad whose list is wide enough for two columns of at least 280 pt (the 13" iPad upright beside the pane, or wider), the aisles are set in two columns, or three when the page has room (the 13" iPad held sideways with the sidebar hidden; the page then widens to 1,004 pt), read down and then across, each aisle whole and the tallest column as short as the order allows (`ShoppingAisleColumns`); phones, the Duo, the Mac and accessibility text sizes keep the one list.
- **The Recipes index fills a wide iPad page.** On an iPad whose list has room for two columns of at least 380 pt (the 11" or 13" iPad held sideways beside the sidebar, the 11" iPad Pro upright with the sidebar hidden, or wider), the Recipes, Saved and Everyone lists widen to the Kitchen's 1,120 pt and sets its rows in two columns, read across and then down, with a hairline between the rows of each column (`RecipeIndexColumns`). The page widens only when two columns are drawn: loading, empty and one-recipe lists, phones, the Duo, the Mac, narrower windows and accessibility text sizes keep the one 720 pt column.

**Fold seam (iOS 27.1).** Built with the iOS 27.1 SDK and running on iOS 27.1 or later, the spread follows the hinge through SwiftUI. `readingFold` (in `KitchenTableSpread.swift`) reads `GeometryProxy.reservedRegions(kind: .division, options: .includeInactive, layoutDirectionBehavior: .fixed)`, asking for inactive regions too because open flat iOS marks the iPhone Duo's fold inactive and a plain query leaves it out, and reads the hinge's status and angle through `onHingeChange` (`DeviceHinge`). `FoldRegionChoice` picks a Reserved Region `.division` (a vertical fold may be inactive; the tabletop band takes only an active fold) and passes it to `BookSpreadLayout.resolve(division:)`; `KitchenTableSpread` then draws the gutter across the hinge and the pages fill each side. The shell's sidebar decision gets the same division. There is no UIKit probe any more. The code sits behind `SPOONJOY_IOS_27_1_SDK`, which the iOS target defines only for the 27.1 and newer SDKs, plus `#available(iOS 27.1, *)`. CI and TestFlight build with Xcode 27.1, so shipping builds include it; a build on an older Xcode compiles it out and keeps the width heuristic. The shopping list and its recipes part at the same fold (`ShoppingRecipeSources.layout`).

**Duo postures (iOS 27.1).** `TabletopLayout.posture(hingeStatus:angleDegrees:)` turns the hinge into one of four postures, and cook mode and the recipe follow it:

| Hinge | Posture | Cook mode | Recipe |
| --- | --- | --- | --- |
| Closed (outer screen) | `closedGlance` | Folded shut mid-cook, the cover becomes a kitchen timer: the step's title in display type twice the page's size, the step's timer ring when it has one, and a full-width Next step with Show step under it. Opened on the cover, cook mode is the one-page cook mode of every other iPhone. | One page |
| Partly open, 60° to 140° | `tabletop` | Held tall, split at the fold: the step above it, facing the cook, and the checklist and controls below it, flat on the counter. At accessibility text sizes the dock's three buttons give way to whole-label buttons stacked above the checklist. | The method above the fold and the selected step's ingredients below it |
| Open, 150° or more | `openFlat` | The two-page spread with the page turn | The two-page spread |
| Under 60°, or unknown | `single` | One page | One page |

Between 140° and 150° the hinge's own status decides, and with no angle `partiallyOpen` means tabletop and `fullyOpen` means open flat. Whether the screen is tall enough to split stays with `TabletopLayout.resolve`: either half shorter than `TabletopLayout.minimumHalfHeight` keeps the single page, as does a wide screen, and a half-open hinge with no division rect splits at the middle of the window. A timer keeps running through every fold, because the postures change only the layout. DEBUG builds launched with `-SpoonjoyForcePosture tabletop`, `flat` or `closed` report that hinge on any simulator, which is how the Tabletop journey checks the split and, across relaunches, that a timer keeps its end time. The Duo tour workflow (run on demand) folds a real iPhone Duo simulator through DeviceHub: it runs the tabletop journey on the real hinge and the Spread journey open flat and wide, then, in one launch with a timer running, moves the hinge through open flat, tabletop and shut, and fails if cook mode misses a posture or the timer's end date changes (the DEBUG `CookTimerProbe` log). The rest of the tour is photographs. Sources: Apple's iPhone Duo tech talks, <https://developer.apple.com/videos/play/tech-talks/111464/> and <https://developer.apple.com/videos/play/tech-talks/111466/>.

## System (1.1)

Release 1.1 turns the Kitchen Table into a full system with a night appearance. The app follows the system appearance; nothing pins it to light. Native tokens live in `KitchenTableTheme` (app) and `SpoonjoyCore/Design` (motion, haptics, contrast). Since 1.2 every colour, radius, shadow, space and type value comes from ouro-ui-core's `cookbook` theme through Ouro HX (`OuroTokens.cookbook` and its `extras`), the same source web reads; no colour is written by hand under `Apps/Spoonjoy/Shared/Design/`. The day and night values below are that theme's.

**Type scale.** Since 1.2 the roles use web's three typefaces, bundled in the app (all SIL OFL): Fraunces for titles, step names and the cook-step instruction; Source Serif 4 for ingredients, instructions, notes and stories; IBM Plex Sans Condensed for buttons, meta, eyebrows and labels. Each role is one cookbook type token (`sj-type-*`, `KitchenTypeRole`) set with `Font.custom(_:size:relativeTo:)`, so it scales with Dynamic Type up to AX5; a face that fails to register falls back to the system serif or sans. System chrome (tab bar, toolbars, menus, alerts, sheets' chrome) and timer digits stay San Francisco. A navigation bar's large title on iPhone and iPad is the screen's title, so it is set in `largeTitle` (`SpoonjoyFonts.styleNavigationBarLargeTitles`) and keeps the bar's own behaviour: it collapses on scroll to an inline title in San Francisco, names the back button and stays a header for VoiceOver.

| Role | Token | Use |
| --- | --- | --- |
| `largeTitle`, `displayTitle` | `sj-type-display`, Fraunces | Screen titles such as Kitchen |
| `recipeTitle`, `stepNumeral` | `sj-type-title`, Fraunces | A recipe's name; the cook step's numeral |
| `sectionTitle`, `indexTitle` | `sj-type-section`, Fraunces | Section headers and index rows |
| `stepTitle` | `sj-type-step`, Fraunces | A step's name |
| `cookStep` | `sj-type-display`, Fraunces | The step in cook mode, read from arm's length |
| `cookInstruction`, `spreadInstruction` | `sj-type-instruction`, Fraunces | The current step's instruction on the recipe page and the Duo spread |
| `story`, `instructionBody`, `bodyNote` | `sj-type-body`, Source Serif 4 | Stories, instructions, ingredient names |
| `control`, `objectTitle` | `sj-type-ui`, Plex Sans Condensed | Buttons and controls |
| `uiLabel`, `meta` | `sj-type-meta`, Plex Sans Condensed | Times, counts, attributions |
| `eyebrow`, `runningHead` | `sj-type-eyebrow`, Plex Sans Condensed | Uppercase brass eyebrows, tracked `sj-tracking-eyebrow` (0.18em) |
| timer | SF light, monospaced digits | Running timers, so digits don't jitter |

**Roles in both appearances.** Each role is one dynamic colour that resolves per appearance.

| Role | Day | Night | Job |
| --- | --- | --- | --- |
| `page` | Bone #FBFAF4 | #1E1C19 | The page behind everything |
| `raised` | #FFFEFA | #282522 | Sheets, panels and raised rows |
| `ink` | Charcoal #28231D | #F2EEE6 | Primary text |
| `ink2` | #635D54 | #C8C0B4 | Secondary text |
| `onInk` | Bone #FBFAF4 | #1F1D1A | Labels on ink, action and brass fills |
| `hairline` | Charcoal at 18% | Bone at 16% | Rules and borders |
| `brass` | #9B6834 | #C4945C | State and selection, never large fills |
| `action` | Charcoal #28231D | Amber #B9854B | The primary action fill |
| `tomato` | #A24A38 | #E58263 | Errors and destructive actions |
| `herb` | #596A4F | #A4B578 | Success |
| `onPhoto` | Bone | #F1E6D3 | Text over photographs |

Every text role passes WCAG AA (4.5:1) on `page` and `raised` in both appearances, as do labels on the action, brass and tomato fills; `KitchenContrastTests` measures each pair from the theme source.

**Glass.** Liquid Glass is for controls that float over content: the tab bar, toolbars, the cook dock and the timer chip. Prefer system components, which bring their own glass. Content (recipe text, lists, photos) never sits on glass. There is one filled button per screen, a solid `action` capsule on interactive glass (charcoal by day, amber at night, as on web); everything else is glass or text. Group neighbouring glass controls in one `GlassEffectContainer` so they merge and split together.

The glass rules:

- Glass is only for chrome floating over content. Never stack glass on glass: a control inside a glass toolbar or dock uses the container's glass, not its own second layer.
- Controls over a photo (the cover's back, share and favourite buttons) use clear `.glass` so the photo shows through.
- A group that morphs (the cook dock, where Back splits off once there is a step to go back to) shares one `GlassEffectContainer` and one namespace of `glassEffectID`s, and animates on `KitchenSpring.glide`. Under Reduce Motion the pieces leave the morph and fade instead.
- Buttons are Ouro's (`OuroButtonStyle`, `.buttonStyle(.ouro(…))`), mapped as web Spoonjoy maps them: the screen's main action is `.solid`, painted in `action` (charcoal by day, amber at night) through `.ouroAction(light:dark:)` at the root, as web sets `--ouro-action`; a confirmed delete is `.solid` in the destructive tone; a secondary action is `.outline` in the secondary tone; a quiet one is `.plain` in the secondary tone. Every one is a squircle capsule with Ouro's press. No bespoke `ButtonStyle`.
- A control that can't act right now is left out of a glass group rather than shown dimmed, unless its absence would hide where the reader is.

**Grid.** Spacing is a multiple of 4 pt (`KitchenTableTheme.Spacing`). Screen margins are 24 pt on iPhone, 32 pt on iPad and Mac, and 40 pt on the side of a page that meets the iPhone Duo fold. Touch targets stay at least 44 pt.

**Radii.** Corners keep their meaning: 0 pt for full-bleed edges, 4 pt for media, 8 pt for panels and sheets, and 999 pt (a capsule) for controls. Every corner is a squircle, capsules included: each `Capsule`, `RoundedRectangle`, `UnevenRoundedRectangle` and `.rect(cornerRadius:)` names `style: .continuous`, and nothing uses `.cornerRadius(_:)` (Ari, 2026-11-20: "squircle ONLY"). Only true circles stay round: `Circle()` icon buttons, check circles, round avatars, switches, presence dots and spinners. `scripts/check-native-design-language.rb` fails on any circular corner under `Apps` and `Sources`.

**Motion.** Motion uses springs in SwiftUI's response and damping terms (`KitchenSpring`): snappy 0.32/0.86 for small state changes, glide 0.42/0.82 for the tab lens and glass morphs, page turn 0.5/0.88 for cook steps, zoom 0.45/0.9 for a cover opening into its recipe, and bounce 0.35/0.6 for a checked ingredient. With Reduce Motion on, every spring becomes a 0.2 s crossfade and nothing moves: `KitchenMotion.step` makes the decision, `KitchenMotion.animation` and `kitchenAnimation` animate with it, and `kitchenTransition` swaps any slide, zoom or page turn for opacity. The crossfade's length and curve and the opacity rule are Ouro HX's (`OuroMotion`); the named springs are Spoonjoy's own, since Ouro HX has one spring.

**Haptics.** Haptics mark moments, not every tap (`KitchenHapticMoment`, played through `sensoryFeedback`): checking an ingredient or a list item plays selection, turning a step a light impact, starting a timer a medium impact, a timer or cook finishing success, and confirming a destructive action warning. Each moment plays the Ouro HX moment of the same meaning (`OuroHapticMoment`: checked, stepped, started, finished, warned), except a step turn, which keeps Spoonjoy's full-strength light impact because Ouro HX's `turned` is softer.

## Same Look, Platform Behaviour (1.2)

Release 1.2 makes web and native one look. Both read ouro-ui-core's `cookbook` theme: web vendors its generated CSS, and the app reads `OuroTokens.cookbook` through Ouro HX. Neither side writes a colour, radius, space or type value by hand, so a change lands in core once and reaches both.

What converges on web's look:
- Ingredient rows: serif name, muted serif aisle in sentence case, quantity on the right, no per-row cart icon.
- Checks: a checked ingredient or list item is brass with a bone tick. Herb stays for cooked and finished.
- Section headers (`KitchenSectionHeader`): eyebrow, Fraunces title, right-aligned tracked meta, a rule below; a section's action sits on the header line.
- Button labels in Plex Sans Condensed semibold.
- Photos at `sj-radius-photo`, covers and thumbnails at `sj-radius-small`, lifted covers with `sj-shadow-soft`.

What web took from native: the cover placeholder (a vellum-to-brass wash with a brass Fraunces initial), and the cook step's reading treatment (Fraunces instruction, brass step numeral, a vellum-and-brass timer ring).

**Stays native.** These follow Apple, not web:
- Navigation: `NavigationStack`/`NavigationSplitView`, the Liquid Glass tab bar and search, toolbars, back gestures.
- Sheets, popovers, menus, context menus, alerts and the share sheet.
- Liquid Glass materials and capsule and circle glass controls.
- Haptics (`KitchenHaptics`, `OuroHaptics`).
- The Dynamic Island and the Live Activity layout; timer digits stay SF.
- Siri, App Intents, Spotlight snippets and widgets' system chrome.
- Dynamic Type, Reduce Motion, increased contrast (`KitchenContrast`) and VoiceOver behaviour.
- Duo fold postures and the book spread.
- The Mac menu bar, windows and keyboard shortcuts.

**Stays web.** The charcoal phone tab bar, the 6px control radius, the browser's own form controls, and print styles. Web's print block keeps its own literal values and is exempt from the no-literal token rule.

**Deliberate differences.** Each is the platform's idiom, not drift:

| Where | Native | Web | Why |
| --- | --- | --- | --- |
| Checks | Circle | Rounded square | The filled circle is the iOS checklist idiom; the colour matches. |
| Profile title | The handle with "@" | The bare username, under a "Chef profile" eyebrow | On native the title is the handle, written as one. |
| Add to list on one ingredient | Context menu and a named accessibility action ("Add to list"); no swipe action; the page's Add to list button stays | No per-row action | Rows are not in a `List`, so a swipe would fight scrolling and tap-to-check. |
| Cook-step size on a phone | Display size | Step size below the `md` breakpoint, display size from `md` | A long instruction at display size fills a 393 px browser page and hides the timer. |
| Timer ring | Digits inside a ring of 184 pt at the default text size, scaling with Dynamic Type; never under 120 pt, or 88 pt where the page leaves less room (`CookTimerRingFace`) | 80 or 96 px, beside the digits | Web keeps its timer row layout. |
| Cover placeholder for VoiceOver | Hidden: the row or cover is labelled by its recipe title | On the recipe header, visually hidden "Cover coming soon", or "Awaiting first photo" for the recipe's owner | Both show the brass initial and no visible prompt there; web's pantry grid still shows a visible "Cover coming soon". |
| Section header eyebrow | Hidden from VoiceOver; the header is one element, title as label and meta as value | Read as text | One VoiceOver stop per header. |
| Kitchen lead recipe | `RecipeLead` on the counter | A full-width table of contents (spoonjoy-v2 #354) | Not yet reconciled; review with the next Kitchen change. |

## Anti-Patterns

- A generic grouped SwiftUI CRUD app.
- Default cards as decorative containers.
- Section cards inside page sections.
- Equal-weight recipe grids as the primary structure.
- Equal-weight recipe grids as the main experience.
- Decorative glass, fake paper, fake leather, or ornamental skeuomorphism.
- Web hover states and custom menu behavior copied into native code.
- Tiny cooking/shopping controls.
- Destructive actions competing with cooking, saving, sharing, or shopping.
- Rebuilding native sheets, share flows, search, edit mode, or swipe actions by hand without a clear product reason.

## Native Design Review Contract

`design-review.json` is the fail-closed artifact for visual and accessibility review. The schema has booleans `mobileScreenshot`, `desktopScreenshot`, `dynamicType`, `voiceOverLabels`, `keyboardNavigation`, `contrast`, and `kitchenTableHierarchy`, a `screenshotRoute`, route-specific signed-in proof fields, and `accessibilityProofArtifacts` for iPhone, iPad, and macOS. Kitchen captures include `kitchenSignedInSurface` and `kitchenSeedAccountID`; search captures include `searchNativeSurface`, exact `searchScopes`, `searchSeedAccountID`, and `searchSurfaceProofArtifacts` emitted by the visible Search view during capture; settings captures include `settingsSignedInSurface`, `settingsVisualFocus`, `settingsSeedAccountID`, `settingsSections`, and `settingsSurfaceProofArtifacts` emitted by the visible Settings view during capture. Profile-focused settings captures include `settingsProfileSurface`; notification-focused settings captures scroll directly to the device notification panel and include `settingsNotificationAPNsSurface` plus the visible `This Device`, `Notification Sync`, and `API Tokens` section proofs. Runtime screenshot blockers belong in `design-review-blocked.json`, not inline `blockers[]`.

Each accessibility proof must be emitted by the running Spoonjoy app through `SPOONJOY_SCREENSHOT_ACCESSIBILITY_PROOF_PATH`; the screenshot harness may wait for, validate, and copy proof files, but must not fabricate them. Proof files must include `emittedBy: SpoonjoyApp`, the expected platform `bundleIdentifier`, `minimumTargetSize`, the same `dynamicType`, `voiceOverLabels`, `keyboardNavigation`, `contrast`, and `kitchenTableHierarchy` guarantees, observed SwiftUI environment values `observedDynamicTypeSize` and `observedReduceMotion`, route-specific `routeEvidence`, plus an `offlineIndicatorProof`. The app cannot see its own frames, so neither the app nor the manifest may claim `reduceMotion`, `noOverlap`, `textFits`, `controlsOnScreen`, or `noTinyClusters`; Reduce Motion is reported only as `observedReduceMotion`. `noOverlap`, `textFits` and `controlsOnScreen` appear on an iPhone or iPad proof only when the capture ran with `SPOONJOY_SCREENSHOT_LAYOUT_AUDIT_XCTESTRUN`: then `LayoutAuditUITests` relaunches the route, checks the app drew the requested text size, measures the element frames, then takes a screenshot and reads the drawn text from it, and the proof's `layoutAudit` names the audit (`emittedBy: SpoonjoyLayoutAuditUITests`) whose measured values they must equal. `noOverlap` means no two visible controls' frames cross, apart from a control inside another. `controlsOnScreen` means no control runs off the screen, or off a scroll view's edge where nothing else in that scroll view starts at or past that edge; a control wholly off screen outside any scroll view counts as clipped with nothing visible. `textFits` means every visible label lies inside its container and the screen, and no drawn line ends in an ellipsis unless its label does; truncation is read from the pixels, so a view whose accessibility label differs from its drawn text is judged by what it draws. The ellipsis exemption trusts the accessibility label: a line is not reported when the element holding its centre has a label ending in an ellipsis, so a view whose label legitimately ends in "…" hides a real truncation of its drawn text, and a line can be credited to the wrong element when frames nest tightly. Text clipped without an ellipsis is caught only when its frame leaves its container or the screen, and text is not compared with other text or with controls, so text drawn over text or over a button is not caught. The element snapshot and the screenshot are taken one after the other, not at once, so a screen still animating can differ between them. The audit covers only the first visible screen.

Default CI does not gate on the layout audit yet: a false measured field is recorded, not failed. `SPOONJOY_REQUIRE_LAYOUT_AUDIT=1` turns on strict mode in `scripts/capture-native-screenshots.sh` and `scripts/validate-design-review.rb`, and it fails closed: a blocked capture (including a failed layout audit), a proof without its layout audit, a measured field that is missing, an audit that measured no controls or text or read no drawn text, or any finding not listed in `scripts/layout-audit-known-findings.json` fails. Strict mode is for iPhone and iPad captures only, because the audit runs under XCUITest on iOS simulators; the capture script refuses strict mode with `--capture-platform all` or `macos`. Each listed finding names its route, text size, kind and elements (each by its identifier or `label:<label>`; either matches, because XCUITest reports an SF Symbol name as a dock button's identifier on some runs and none on others) and is owned by the accessibility polish task (Task 10), which must fix it, remove the entry and make strict mode the default.

`routeEvidence` must name the actual visible route anchors for VoiceOver labels, keyboard navigation targets, dynamic type text styles, contrast pairs, hierarchy anchors, and declared layout guards (`declaredLayoutGuards`, which name the intent of the layout code and are not measurements); it must not be a route-agnostic list of true booleans. The `offlineIndicatorProof` must name `OfflineStatusView`, list the visibleStates `offline`, `stale`, `queuedWork`, `syncFailure`, `conflict`, `blocker`, and `destructiveConfirmation`, list dismissibleStates `offline` and `stale`, list severeStates `queuedWork`, `syncFailure`, `conflict`, `blocker`, and `destructiveConfirmation`, record hidden states `synced` and `dismissed`, and prove the VoiceOver label, `Hide offline status` dismiss button label, and severity-correct state mapping.

The manifest is not a substitute for screenshots or human-grade review, but it must make these native surface obligations explicit:

- Sign-in opens on web's editorial lead under the Spoonjoy wordmark (`KITCHEN SIGN-IN`, "Keep the good recipes close." in display Fraunces, one serif sentence), then the provider capsules (Sign in with Apple first), an "or" rule, capsule fields and the primary Sign in capsule. On the Mac the lead takes the left column, as web's desktop does.
- Kitchen includes a lead food/cookbook/list object, `KitchenMasthead`, `RecipeLead`, `RecipeIndex`, and `CookbookShelf`.
- Recipe Detail follows the web recipe structure (the 2026-11-17 one-book target): hero/provenance, with an edge-to-edge hero cover that stretches on pull, under glass Back, Share and More (the photo, or the recipe's vellum initial tile at hero size when it has none, so no page says "Photo not added"; adding a photo stays under More); a serif title; the chef's byline with their photo (`By maya`, opening their page); provenance under a hairline (`originally from example.com ↗`, linking out, and `forked from jules · Lemon Pasta`); the story on a 3-point brass rule; one meta row (`23 min · Serves 4`) whose inline serves control opens a stepper that scales every amount; `Cook` as the only filled action, with glass `Save` and `Add to list` and everything else in More; `Clear progress` on the Steps heading; a modal `Save to Cookbook` flow, with Saved over the cookbooks on someone else's recipe and a filled bookmark once the recipe is kept anywhere, web-parity `Steps` with per-step `Ingredients`, step-output dependency rows, checkable progress rows, and `Cooks`.
- Shopping List uses receipt rows, large check controls, native `List`/`Section` grouping, edit/check affordances, and stable ordering.
- Cook Mode uses one focused step, persisted progress, large controls, duration/native-timer affordances, and no dense multi-step primary list.
- Search uses native `.searchable` scopes, typed rows, and the accepted scopes `all`, `recipes`, `cookbooks`, `chefs`, and `shopping-list`.
- My Recipes and Saved Recipes are separate personal drawers; Saved Recipes come from Saved and owned cookbooks, not authorship.
- Chefs is a first-class route and sidebar destination, not a search alias.
- Capture creates a local draft and does not claim server recipe writes before backend support exists.
- Settings shows offline/auth/environment state and validation state through quiet native rows or forms.

Later static app-surface checks should inspect SwiftUI sources directly for `KitchenView`, `RecipeDetailView`, `CookModeView`, `ShoppingListView`, `SearchView`, `CaptureDraftView`, `SettingsView`, `ReceiptListView`, `KitchenSafeControls`, and `KitchenTableTheme`. Those checks should reject placeholder shells such as `Text("Native shell ready")`, root-only generic grouped lists, default `CardView` containers, raw Spoonjoy color literals outside theme tokens, copied CSS/Tailwind class names, `WKWebView`, custom web nav docks, shared iOS `.onHover`, and fixed raw `.font(.system(size: ...))` in primary surfaces.

## Native Product Backlog Seeds

The web UI audit's product backlog becomes native product work, not porting leftovers:

- Persist cook-mode progress across reloads, screen locks, and app relaunches.
- Treat recipe step `duration` as Spoonjoy API minutes everywhere, add duration/rest cues where recipe data supports them, and hand actual countdowns to the native system timer on iPhone and iPad. The Mac has none, so there Spoonjoy counts the step down itself while the app is open.
- Add a hands-free cook-mode text setting after kitchen use.
- Group shopping-list items by recipe/source when multiple meal plans are active.
- Add smarter duplicate review for near-matches before merging quantities.

## Risk

The main design risk is over-native flattening: default SwiftUI can make Spoonjoy feel like any other list app. Use native mechanics, but keep Spoonjoy's cookbook authorship, food hierarchy, and object grammar.
