// Records what spoonjoy-v2's own code writes for the recipe page's layout: its mise en place lists, its judged amounts
// ("to taste") and which parts each combination of choices shows. RecipeLayoutTests hold the app to the recording.
//
//   cd <a spoonjoy-v2 checkout with node_modules, and no changes of its own>
//   npx tsx <this repo>/scripts/record-v2-recipe-layout.mts > <this repo>/docs/source/spoonjoy-v2-recipe-layout.json
import { execFileSync } from "node:child_process";
import { pathToFileURL } from "node:url";

const web = (path: string) => import(pathToFileURL(`${process.cwd()}/${path}`).href);
const { miseEnPlaceLines, DEFAULT_RECIPE_VIEW, RECIPE_VIEW_CHOICES, RECIPE_VIEW_CHOICE_LABELS, INGREDIENTS_HIDDEN, RECIPE_PAGE_MAX_NOTES } =
  await web("app/domains/cooking/model/recipe-page.ts");
const { judgedAmount, ingredientLine, formatAmount } = await web("app/domains/food-knowledge/model/quantity.ts");
const { shownParts } = await web("app/components/cook/cook-layout.ts");
const { LONG_RECIPE, MEDIUM_RECIPE } = await web("scripts/fixtures/cookable-recipes.mjs");

type Row = [quantity: number | null, unit: string, name: string];
const step = (...rows: Row[]) => ({ ingredients: rows.map(([quantity, unit, name]) => ({ quantity, unit, name })) });

// The web's two full-length fixture recipes, the cases of its test/domains/cooking/recipe-page.test.tsx, then odd words.
const recipes = [
  ...[LONG_RECIPE, MEDIUM_RECIPE].map((recipe: any) => ({
    name: recipe.title,
    steps: recipe.steps.map((each: any) => ({ ingredients: each.ingredients })),
  })),
  { name: "Flour by volume and by weight", steps: [step([1, "cup", "Flour"], [null, "", "salt"]), step([100, "g", "flour"], [1, "cup", "flour"])] },
  {
    name: "Risotto to taste",
    steps: [
      step([1, "to taste", "salt"], [1, "to taste", "pepper"]),
      step([1, "to taste", "parmesan cheese"], [50, "g", "parmesan cheese"]),
      step([null, "to taste", "Parmesan cheese"], [1, "", "olive oil, as needed"]),
    ],
  },
  { name: "Salt measured and judged", steps: [step([1, "tsp", "salt"]), step([1, "to taste", "salt"])] },
  {
    name: "Odd words",
    steps: [
      step([2, " To Taste. ", "Chilli"], [1, "to taste", " chilli "], [1, "for garnish", "chilli"], [1, "whole", "Sea salt (to taste)"], [1, "", "sea salt (to taste)"]),
      step([3, "whole", "lemons"], [1, "tsp", "stock, as needed"], [0, "", "ice"], [2, "clove", "garlic"], [1, "cloves", "garlic"], [1, "Clove", "garlic"]),
      step([100, "ml", "milk"], [1, "cup", "milk"], [1, "cup", "cr\u00e8me"], [1, "cup", "cre\u0300me"]),
    ],
  },
  // Used once each, so none is added up. Half of 1.125 cups sits on a rounding edge: converting it there and back would
  // change its line.
  { name: "Odd fractions, used once", steps: [step([1.125, "cup", "flour"], [1.375, "pint", "stock"], [2.4, "oz", "butter"], [0.7, "lb", "beef"], [2.2, "tbsp", "oil"])] },
];
const lists = recipes.map((recipe) => ({
  ...recipe,
  lists: [0.5, 1, 1.5, 2, 3].flatMap((scale) =>
    ["original", "metric", "us", "imperial"].map((unitSystem) => ({ scale, unitSystem, lines: miseEnPlaceLines(recipe.steps, { scale, unitSystem }) })),
  ),
}));

const units = [
  "to taste", "As Needed", "as desired", "as required", "if needed", "if desired", "optional", "for garnish", "to garnish", "for serving",
  "to serve", "for dusting", "for frying", "for greasing", "to finish", " to-taste ", "tsp", "", "whole", " Whole ", null, "pinch to taste",
];
const names = ["salt", "salt, to taste", "salt (as needed)", "tomato taste", "oil as required.", "to taste", "potato taste", "salt to taste and pepper"];
const amounts = units.flatMap((unit) =>
  names.map((name) => {
    const amount = formatAmount(1, unit);
    return { unit, name, amount, judged: judgedAmount({ unit, name }), line: ingredientLine(amount, { unit, name }) };
  }),
);

const parts = Array.from({ length: 64 }, (_, bits) => {
  const [miseEnPlace, stepAmounts, notes, largeText, hasIngredients, hasNotes] = [32, 16, 8, 4, 2, 1].map((bit) => (bits & bit) !== 0);
  const view = { miseEnPlace, stepAmounts, notes, largeText };
  const page = { steps: [hasIngredients ? step([1, "cup", "rice"]) : step()], nextTimeNotes: hasNotes ? ["Less salt."] : [] };
  return { view, hasIngredients, hasNotes, shown: shownParts({ view, page, onShowIngredients() {} }) };
});

const rows = (values: unknown[]) => `[\n${values.map((value) => JSON.stringify(value)).join(",\n")}\n]`;
const git = (...args: string[]) => execFileSync("git", args, { encoding: "utf8" }).trim();
if (git("status", "--porcelain", "--untracked-files=no")) throw new Error("This spoonjoy-v2 checkout has changes, so its commit wouldn't say what was recorded.");
const commit = git("rev-parse", "HEAD");
const choices = RECIPE_VIEW_CHOICES.map((name: string) => ({ name, label: RECIPE_VIEW_CHOICE_LABELS[name], on: DEFAULT_RECIPE_VIEW[name] }));
console.log(
  `{"commit": ${JSON.stringify(commit)},\n"choices": ${rows(choices)},\n"ingredientsHidden": ${JSON.stringify(INGREDIENTS_HIDDEN)},\n"maxNotes": ${RECIPE_PAGE_MAX_NOTES},\n` +
    `"recipes": [\n${lists.map((recipe) => `{"name": ${JSON.stringify(recipe.name)}, "steps": ${JSON.stringify(recipe.steps)},\n"lists": ${rows(recipe.lists)}}`).join(",\n")}\n],\n` +
    `"amounts": ${rows(amounts)},\n"parts": ${rows(parts)}}`,
);
