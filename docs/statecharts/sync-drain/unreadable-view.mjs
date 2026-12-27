export const title = "A saved change to a recipe's tags that can't be read";
const forgotten = (v) => v.open && v.pc === "idle" && v.ahead === "queued" && v.refused && !v.aheadShown;
const settled = (v) => v.ahead !== "queued" && v.other === "sent" && v.same === "sent";
const nothingToReview = (v) => v.pc === "idle" && v.review && v.u === "gone" && v.ahead !== "queued";
export const state = (v) => {
  if (!v.open) return v.u === "gone" ? "App closed, change discarded" : "App closed, change still saved";
  if (v.u === "gone") {
    if (nothingToReview(v)) return "Discarded, but the app says changes need review";
    return settled(v) ? "Discarded, nothing left to send" : "Discarded, other changes waiting";
  }
  if (forgotten(v)) return "Turned down, but the recipe doesn't say so";
  if (v.stopped) return "Nothing behind the change is sent";
  if (!v.banner) return v.known ? "Held, but nothing offers Discard" : "Not noticed yet";
  if (v.aheadShown) return "Held behind another held change to its recipe";
  return v.other === "sent" ? "Held with Discard, the other recipe's change sent" : "Held with Discard, the other recipe's change waiting";
};
export const group = (v) => {
  if (forgotten(v) || v.stopped || nothingToReview(v) || (v.open && v.known && v.u === "queued" && !v.banner)) return "broken";
  if (v.u === "gone" && settled(v)) return "done";
  return "waiting";
};
export const colors = { broken: "orange", done: "teal", waiting: "blue" };
export const step = (action) => ({
  SyncStarts: "a sync starts",
  SyncFindsNoConnection: "a sync finds no connection",
  AheadIsTurnedDown: "the server turns down the change ahead of it",
  AheadIsToldToTryLater: "the change ahead of it can't be sent yet",
  AheadIsSent: "the change ahead of it is sent",
  AheadIsGone: "the sync finds nothing ahead of it",
  UnreadableWaits: "it waits behind the change ahead",
  SyncIsCutShort: "the sync is cut short",
  UnreadableIsHeld: "the sync holds the change",
  UnreadableStopsTheSync: "the change stops the sync",
  UnreadableIsGone: "the sync finds the change gone",
  OtherRecipeIsSent: "the other recipe's change is sent",
  ServerSaysTryLater: "the server says try later",
  SameRecipeWaits: "the recipe's later change waits",
  SameRecipeIsSent: "the recipe's later change is sent",
  SyncEnds: "the sync ends",
  YouDiscardTheOneAhead: "you discard the one ahead of it",
  YouDiscardIt: "you discard it",
  YouCloseTheApp: "you close the app",
  YouOpenTheApp: "you open the app",
  TheConnectionChanges: "the connection changes",
})[action] ?? action;
