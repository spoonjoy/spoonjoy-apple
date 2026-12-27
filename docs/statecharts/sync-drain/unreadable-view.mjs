export const title = "A saved change to a recipe's tags that can't be read";
export const state = (v) => {
  if (!v.open) return v.u === "gone" ? "App closed, change discarded" : "App closed, change still saved";
  if (v.u === "gone") {
    if (v.review) return "Discarded, but the app says changes need review";
    return v.same === "sent" ? "Discarded, everything else is sent" : "Discarded, the recipe's later change can go";
  }
  if (v.stopped) return "Nothing behind the change is sent";
  if (!v.banner) return v.known ? "Held, but nothing offers Discard" : "Not noticed yet";
  return v.other === "sent" ? "Held with Discard, other recipes' changes sent" : "Held with Discard, other changes waiting";
};
export const group = (v) => {
  if (v.stopped || (v.review && v.u === "gone") || (v.open && v.known && v.u === "queued" && !v.banner)) return "broken";
  if (v.u === "gone" && v.same === "sent") return "done";
  return "waiting";
};
export const colors = { broken: "orange", done: "teal", waiting: "blue" };
export const step = (action) => ({
  SyncStarts: "a sync starts",
  SyncFindsNoConnection: "a sync finds no connection",
  UnreadableIsHeld: "the sync holds the change",
  UnreadableStopsTheSync: "the change stops the sync",
  UnreadableIsGone: "the sync finds the change gone",
  OtherRecipeIsSent: "the other recipe's change is sent",
  ServerSaysTryLater: "the server says try later",
  SameRecipeWaits: "the recipe's later change waits",
  SameRecipeIsSent: "the recipe's later change is sent",
  SyncEnds: "the sync ends",
  YouDiscardIt: "you discard it",
  YouCloseTheApp: "you close the app",
  YouOpenTheApp: "you open the app",
  TheConnectionChanges: "the connection changes",
})[action] ?? action;
