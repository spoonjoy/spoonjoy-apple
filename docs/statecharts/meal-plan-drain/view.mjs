export const title = "A meal planned offline whose recipe is gone";
export const state = (v) => {
  const q = new Set(v.queued);
  const shop = q.has("Shop") ? "shopping waiting" : "week shopped for";
  if (q.has("Add") && q.has("Remove")) return `Meal and its removal waiting, ${shop}`;
  if (q.has("Add") && v.refused) return `Meal says why it can't be planned, ${shop}`;
  if (q.has("Add") && v.meal !== "never") return `Meal waiting, the server has had it, ${shop}`;
  if (q.has("Add")) return `Meal waiting to send, ${shop}`;
  if (q.has("Remove")) return `Removal waiting, ${shop}`;
  return v.meal === "on" ? `Meal on the server's plan, ${shop}` : `Nothing left of the meal, ${shop}`;
};
export const group = (v) => {
  const q = new Set(v.queued);
  if (v.sentAgain || v.stray) return "broken";
  if (q.size === 0) return "done";
  return v.refused ? "refused" : "waiting";
};
export const colors = { broken: "orange", done: "teal", waiting: "blue", refused: "purple" };
export const step = (action) => ({
  ASyncStarts: "a sync starts",
  ChangeSkipped: "a change is skipped, it isn't queued",
  RefusedMealIsKept: "the refused meal is not sent",
  MealIsMarked: "the meal is marked as sent",
  ServerAddsMeal: "the server adds the meal",
  ServerRefusesMeal: "the server refuses the meal",
  RefusalIsSaved: "the refusal is saved",
  MealNeverArrives: "the network drops the meal",
  AnswerIsLost: "the server adds the meal, its answer is lost",
  SyncStopsEarly: "the sync stops early",
  HandlesMove: "the sync reaches the move",
  HandlesShopping: "the sync reaches the shopping",
  HandlesRemoval: "the sync reaches the removal",
  DrainWritesBack: "the sync saves what is left to send",
  YouReadThePlan: "the plan is read",
  AnotherDeviceRemovesIt: "another device removes the meal",
  AnotherDeviceMovesIt: "another device moves the meal",
  ADayPasses: "a day passes",
  YouTakeTheMealOff: "you take the meal off",
  TheAppQuits: "the app is closed",
  Done: null
})[action] ?? action;
