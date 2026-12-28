/// Accessibility identifiers the journeys query, named `<screen>.<element>`.
enum JourneyID {
    // Sign-in identifiers predate the naming scheme; renaming them would churn existing scripts.
    static let signInIdentifier = "native sign-in email or username"
    static let signInPassword = "native sign-in password"
    static let passwordSignIn = "native password sign-in"
    static let signInStatus = "native sign-in status"
    static let signInSettings = "signin.settings"
    // The server picker: the sign-in screen's Server row and its sheet (ServerPickerSheet).
    static let signInServer = "signin.server"
    static let serverBuiltIn = "server.builtIn"
    static let serverOwn = "server.own"
    static let serverAddress = "server.address"
    static let serverUse = "server.use"
    static let serverProblem = "server.problem"

    static let settingsEnvironmentValue = "settings.environment.value"
    static let settingsClose = "settings.close"
    static let settingsSignOut = "settings.signout"
    static let settingsSignIn = "settings.signin"
    static let settingsDownloadData = "settings.downloadData"
    static let settingsDeleteAccount = "settings.deleteAccount"
    static let settingsDeleteAccountConfirm = "settings.deleteAccount.confirm"
    static let settingsDeleteAccountCancel = "settings.deleteAccount.cancel"

    /// The Kitchen root's account button, which opens Settings.
    static let kitchenAccount = "kitchen.account"

    /// The chef page's Kitchen visitors figure, the last of its three.
    static let profileKitchenVisitors = "profile.figure.kitchenVisitors"

    static let kitchenRoot = "kitchen.root"
    /// The hero a kitchen with no recipes and no cookbooks leads with, and its Add a recipe button.
    static let kitchenEmptyHero = "kitchen.emptyHero"
    static let kitchenEmptyHeroCreate = "kitchen.emptyHero.create"
    /// The lead recipe and every Recipe Index row in the Kitchen; the label is the recipe title.
    static let kitchenRecipe = "kitchen.recipe"
    /// The lead recipe's "Open Recipe" button.
    static let kitchenRecipeOpen = "kitchen.recipe.open"
    static let kitchenRecipeCook = "kitchen.recipe.cook"

    /// "Add a recipe" on the Shopping List.
    static let shoppingCreateRecipe = "shopping.createRecipe"
    /// A list a household shares: its field, an item (the label is its text and who added it), the line a view-only member
    /// sees in place of the field, and the page of a list that is gone.
    static let sharedListField = "shopping.shared.field"
    static let sharedListItem = "shopping.shared.item"
    static let sharedListViewOnly = "shopping.shared.viewOnly"
    static let sharedListGone = "shopping.shared.gone"
    static let sharedListShowOwn = "shopping.shared.showOwn"
    /// A list in the title's menu.
    static func shoppingChoice(_ listID: String) -> String { "shopping.choose.\(listID)" }

    /// The persistent Add a recipe button: the Kitchen and Recipes toolbars and the wide layout's toolbar.
    static let addRecipe = "kitchen.addRecipe"
    /// The Kitchen toolbar's Import queue button, which opens Imports.
    static let kitchenImports = "kitchen.imports"
    /// The Add a recipe sheet: the Siri phrase, the Paste a link field, its Import button and Close.
    static let addRecipeSiriPhrase = "addRecipe.siri"
    static let addRecipeClaudeConnect = "addRecipe.claude.connect"
    static let addRecipeLink = "addRecipe.link"
    static let addRecipeImport = "addRecipe.import"
    static let addRecipeClose = "addRecipe.close"
    /// The capture draft on the Imports page; its text includes the draft's link.
    static let captureDraft = "capture.draft"
    /// The Mine, Saved, Everyone and Cookbooks control at the top of the Recipes tab.
    static let recipesPicker = "recipes.picker"
    /// See all on the Kitchen's cookbook shelf, which opens the Cookbooks page.
    static let kitchenSeeAllCookbooks = "kitchen.cookbooks.seeAll"

    /// The Plan page, its buttons, and the sheets that plan and move a meal.
    static let planRoot = "plan.root"
    static let planMeal = "plan.meal"
    static let planMealMore = "plan.meal.more"
    static let planShop = "plan.shop"
    /// The line that says the week's meals are on the shopping list. While they wait to go on it, its id is another.
    static let planShopped = "plan.shopped"
    static let planOpenList = "plan.openList"
    static let planPickRecipe = "plan.pickRecipe"
    static let planServes = "plan.serves"
    static let planMealType = "plan.mealType"
    static let planSave = "plan.save"
    static let planMove = "plan.move"
    /// The button that plans a meal on `day` ("2026-06-08").
    static func planAdd(on day: String) -> String { "plan.add.\(day)" }

    static let editorTitle = "editor.title"
    static let editorServings = "editor.servings"
    static let editorAddStep = "editor.addStep"
    static let editorSave = "editor.save"
    static let editorCancel = "editor.cancel"
    /// The editor's message when a save is blocked or fails.
    static let editorStatus = "editor.status"

    /// Editor step fields. `step` and `ingredient` are 1-based positions in the draft, not server ids.
    static func editorStepTitle(_ step: Int) -> String { "editor.step.\(step).title" }
    static func editorStepDescription(_ step: Int) -> String { "editor.step.\(step).description" }
    static func editorStepAddIngredient(_ step: Int) -> String { "editor.step.\(step).addIngredient" }
    static func editorIngredientName(step: Int, ingredient: Int) -> String { "editor.step.\(step).ingredient.\(ingredient).name" }
    static func editorIngredientQuantity(step: Int, ingredient: Int) -> String { "editor.step.\(step).ingredient.\(ingredient).quantity" }
    static func editorIngredientUnit(step: Int, ingredient: Int) -> String { "editor.step.\(step).ingredient.\(ingredient).unit" }

    /// Reorder controls: a step's move buttons, and an ingredient's reorder menu with its Move Up and Move Down items.
    static func editorStepMoveUp(_ step: Int) -> String { "editor.step.\(step).moveUp" }
    static func editorStepMoveDown(_ step: Int) -> String { "editor.step.\(step).moveDown" }

    /// The "Paste Ingredients" button on a step, and its sheet: the text box, the add button and the preview rows.
    static func editorStepPasteIngredients(_ step: Int) -> String { "editor.step.\(step).pasteIngredients" }
    static let editorPasteText = "editor.paste.text"
    static let editorPasteAdd = "editor.paste.add"
    static func editorPasteRowName(_ row: Int) -> String { "editor.paste.row.\(row).name" }
    static func editorPasteRowQuantity(_ row: Int) -> String { "editor.paste.row.\(row).quantity" }
    static func editorPasteRowUnit(_ row: Int) -> String { "editor.paste.row.\(row).unit" }

    /// Every recipe row (lead and index) in My Recipes.
    static let recipesRow = "recipes.row"

    static let recipeDetailTitle = "recipeDetail.title"
    static func recipeDetailStep(_ step: Int) -> String { "recipeDetail.step.\(step)" }
    static func recipeSpreadStep(_ step: Int) -> String { "recipeSpread.step.\(step)" }
    /// Every ingredient checkbox in a recipe page step (the label is the ingredient), and the Clear progress
    /// button, which on a phone sits in the Steps heading and only exists for VoiceOver once there is progress.
    static let recipeDetailIngredient = "recipeDetail.ingredient"
    static let recipeDetailClearProgress = "recipeDetail.clearProgress"
    /// Add to list in an ingredient row's context menu, which adds that one ingredient.
    static let ingredientAddToList = "ingredient.addToList"
    /// The "Serves 4" chip in the recipe page's meta row, and the stepper in the popover it opens.
    static let recipeServes = "recipe.serves"
    /// Switch to the servings the recipe was planned for, offered while a cook of it is under way at others.
    static let recipeUsePlannedServings = "recipe.usePlannedServings"
    static let recipeServesStepper = "recipe.serves.stepper"

    /// The recipe's cover image, shown once it has a real cover.
    static let recipeDetailCover = "recipeDetail.cover"
    /// The "Edit recipe" item in the detail page's actions menu.
    static let recipeDetailEdit = "recipeDetail.edit"

    /// "Organize" in your own recipe's actions menu, the line of names on the page, and the sheet's parts.
    static let recipeDetailOrganize = "recipeDetail.organize"
    static let recipeDetailOrganizers = "recipeDetail.organizers"
    static let organizeTagField = "organize.tag.field"
    static let organizeTagAdd = "organize.tag.add"
    static let organizeCategoryField = "organize.category.field"
    static let organizeSave = "organize.save"
    static let organizeCancel = "organize.cancel"
    /// My Recipes' Filter button and its sheet: each name's row, and the button that shows the list.
    static let recipesFilter = "recipes.filter"
    static let filterHas = "filter.has"
    static let filterShow = "filter.show"

    /// "Log" in the detail page's actions menu, which opens the Cooks sheet; the sheet's "I cooked this" button and
    /// its "What changed?" note.
    static let recipeDetailLogCook = "recipeDetail.logCook"
    static let cookLogStart = "cookLog.start"
    static let cookLogNote = "cookLog.note"
    /// The form's Log cook button, on the recipe page and in the Cooks sheet.
    static let cookLogSave = "cookLog.save"
    /// The Cooks sheet's Done button; only the sheet has it, while the recipe page shows the same note field.
    static let cookLogDone = "cookLog.done"

    /// The banner over a recipe page when a saved edit was held, and its two choices when the recipe was
    /// changed elsewhere in a field the edit changes too.
    static let heldChangeTitle = "recipe.heldChange.title"
    static let heldChangeKeepMine = "recipe.heldChange.keepMine"
    static let heldChangeUseTheirs = "recipe.heldChange.useTheirs"
    static func heldChangeField(_ field: String, version: String) -> String { "recipe.heldChange.field.\(field).\(version)" }

    /// The recipe detail page's More menu, in the bar over the photo.
    static let recipeDetailActions = "recipeDetail.actions"
    static let recipeDetailRemindersSend = "recipeDetail.remindersSend"
    /// The recipe page's Save button, and its sheet's button that keeps the recipe in Saved or takes it out.
    static let recipeDetailSave = "recipeDetail.save"
    static let recipeDetailSaveInSaved = "recipeDetail.save.saved"
    /// Said in the sheet, under the row whose save failed.
    static let recipeDetailSaveFailure = "recipeDetail.save.failure"
    /// The success or error line under the recipe's actions.
    static let recipeDetailStatus = "recipeDetail.status"

    /// Every Reminders list in the "Send ingredients to" picker; the label is the list name.
    static let remindersList = "reminders.list"
    /// The picker's "Or make a new list" field and its "Create and use" button.
    static let remindersNewListName = "reminders.newListName"
    static let remindersCreateList = "reminders.createList"

    /// The recipe detail page's "Cook" button, and every ingredient checkbox in cook mode (the label is the ingredient).
    static let recipeDetailCook = "recipeDetail.cook"
    /// The line on a public recipe that offers sign-in to someone with no account.
    static let guestSignIn = "recipeDetail.guestSignIn"
    /// The sign-in screen's way back to a cook left part-way through.
    static let signedOutContinueCooking = "signedOut.continueCooking"
    static let cookIngredient = "cookMode.ingredient"
    /// Cook mode's current step page (the pager turns it by a horizontal swipe), its "Recipe · Step N of M" line, the step
    /// text, the "For this step" card and the More menu that holds Scale and Add to list.
    static let cookPage = "cook.page"
    static let cookStepMeta = "cook.step.meta"
    static let cookStepText = "cook.step.text"
    static let cookStepCard = "cook.step.card"
    static let cookMore = "cook.more"
    /// Cook mode's hands-free mic beside More (its label carries its state) and the line under it.
    static let cookVoice = "cookMode.voice"
    static let cookVoiceNotice = "cookMode.voice.notice"
    static let cookVoiceSettings = "cookMode.voice.settings"
    /// Tabletop cook mode's two halves: the step above the fold and the checklist and controls below it.
    static let cookTabletopStep = "cookMode.tabletopStep"
    static let cookTabletopControls = "cookMode.tabletopControls"
    /// Cook mode's "Next step" button in the dock, which regular-width cook mode and tabletop use; compact width swipes.
    static let cookDockNext = "spoonDock.cook.next"
    /// The dock's "Mark step" and Back controls. Back joins the dock's glass once there is a step to go back to.
    static let cookDockDone = "spoonDock.cook.done"
    static let cookDockPrevious = "spoonDock.cook.previous"
    /// The step's timer ring (tapping it starts the timer), its countdown while the step's system alarm runs, and the
    /// Cancel button under the running ring.
    static let cookTimerRing = "cook.timer.ring"
    static let cookTimerRunning = "cook.timer.running"
    static let cookTimerCancel = "cookMode.timer.cancel"
    /// The status line under the ring, such as "10 min timer cancelled."
    static let cookTimerStatus = "cookMode.timer.status"
    /// The red line under the ring when a timer could not be set, such as when the system refuses timers.
    static let cookTimerError = "cookMode.timer.error"
    /// Cook mode on a foldable folded shut mid-cook: the cover's kitchen-timer glance, its Next and "Show step".
    static let cookCoverGlance = "cookMode.coverGlance"
    static let cookCoverGlanceNext = "cookMode.coverGlance.next"
    static let cookCoverGlanceShowStep = "cookMode.coverGlance.showStep"
    static let cookCoverGlanceTitle = "cookMode.coverGlance.title"
    /// Tabletop cook mode's controls at accessibility sizes, stacked above the checklist instead of the dock.
    static let cookTabletopNext = "cookMode.tabletop.next"
    static let cookTabletopMarkDone = "cookMode.tabletop.markDone"
    static let cookTabletopBack = "cookMode.tabletop.back"
    /// The two pages of cook mode's open-flat spread: the left gathers the step's checklist, the right is the step,
    /// which turns. Back and Close sit on the left page, Mark done and Next on the right.
    static let cookSpreadGatherPage = "cookSpread.gatherPage"
    static let cookSpreadStepPage = "cookSpread.stepPage"
    static let cookSpreadBack = "cookSpread.back"
    static let cookSpreadClose = "cookSpread.close"
    static let cookSpreadMarkDone = "cookSpread.markDone"
    static let cookSpreadNext = "cookSpread.next"
    /// The last step's Finish cooking.
    static let cookFinish = "cook.finish"
    /// Done, which replaces Finish cooking once it is pressed.
    static let cookFinishDone = "cook.finish.done"
    /// The recipe stood half-open: the method above the fold and the step's ingredients below it.
    static let recipeTabletopMethod = "recipeTabletop.method"
    static let recipeTabletopIngredients = "recipeTabletop.ingredients"

    /// Every recipe in the Kitchen's "Cooking now"; the label starts with the recipe's title and its step.
    static let kitchenCookingNow = "kitchen.cookingNow"
    static let kitchenCookingNowCard = "kitchen.cookingNow.card"
    /// The tab bar accessory, and its button that goes back to the newest recipe in progress.
    static let cookingNowAccessoryBar = "cookingNow.accessory"
    static let cookingNowAccessoryResume = "cookingNow.accessory.resume"
    /// Compact cook mode's Close, in the toolbar over the full-screen cover.
    static let cookClose = "cook.close"

    /// Every result row in Search.
    static let searchResult = "search.result"

    /// A cookbook page's "Search this cookbook" field and its no-match message.
    static let cookbookSearchField = "cookbook.search.field"
    static let cookbookSearchEmpty = "cookbook.search.empty"
    /// A cookbook owner's tools, each recipe row's Remove, the button that confirms a removal or deletion, and the
    /// message under whichever was turned down.
    static let cookbookOwnerTools = "CookbookOwnerToolsDisclosure"
    static let cookbookTitleField = "cookbook.title"
    static let cookbookRename = "cookbook.rename"
    static let cookbookAdd = "cookbook.add"
    static let cookbookDelete = "cookbook.delete"
    static let cookbookRemove = "cookbook.recipe.remove"
    static let cookbookConfirm = "cookbook.confirm"
    static let cookbookFailure = "cookbook.failure"
    /// An item on the shopping list, and the message about a change to it that was turned down.
    static func shoppingItem(_ id: String) -> String { "shopping.item.\(id)" }
    static let shoppingFailure = "shopping.failure"

    /// Report and block on someone else's recipe: the menu items, a report reason, Send, the thanks line and
    /// Done, the block confirmation, and the page that replaces hidden content.
    static let moderationReport = "moderation.report"
    static let moderationBlock = "moderation.block"
    static func moderationReason(_ reason: String) -> String { "moderation.reason.\(reason)" }
    static let moderationReportSubmit = "moderation.reportSubmit"
    static let moderationReportThanks = "moderation.reportThanks"
    static let moderationReportDone = "moderation.reportDone"
    static let moderationBlockConfirm = "moderation.blockConfirm"
    static let moderationHidden = "moderation.hidden"

    /// Settings > Blocked chefs, each blocked chef's row and Unblock button, and the empty message.
    static let settingsBlockedChefs = "settings.blockedChefs"
    static let blockedChefsRow = "blockedChefs.row"
    static let blockedChefsUnblock = "blockedChefs.unblock"
    static let blockedChefsEmpty = "blockedChefs.empty"

    /// The Cookbooks tab's shelf, and a cookbook page's title block over its cover.
    static let cookbookShelf = "cookbookShelf"
    static let cookbookDetailHero = "CookbookDetailHero"

    /// The not-found page and its "Back to recipes" button.
    static let routeError = "route.error"
    static let routeErrorBack = "route.error.back"
}
