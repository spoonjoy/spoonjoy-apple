export const title = "A recipe renamed here and somewhere else";
const wrong = (v) => v.pc === "idle" && v.settled === "done" && (v.choice === "mine") !== (v.server === "mine");
const undone = (v) => v.later === "sent" && v.servings !== "opened";
export const state = (v) => {
  if (undone(v)) return "Your later edit is undone";
  if (v.settled === "refused") return "Your choice is refused";
  if (v.settled === "none") {
    if (!v.asks) return "Your edit is saved, nothing to ask";
    return v.server === "mine" ? "Asking, though the server took your edit" : "Asking which name to keep";
  }
  if (wrong(v)) return "The recipe has the name you turned away";
  if (v.settled === "queued") return v.server === "mine" ? "Your choice waits, the server took your edit" : "Your choice waits";
  return "Your choice is saved";
};
export const group = (v) => (undone(v) || wrong(v) || v.settled === "refused" ? "broken" : v.settled === "done" || (v.settled === "none" && !v.asks) ? "done" : "waiting");
export const colors = { broken: "orange", done: "teal", waiting: "blue" };
export const step = (action) => ({
  RenamedElsewhere: "it is renamed elsewhere again",
  SyncStarts: "a sync starts",
  ServerTakesTheHeldEdit: "the server takes your edit",
  ServerTurnsItDown: "the server turns your edit down",
  PhoneHearsItWasTaken: "the phone hears it was taken",
  TheAnswerIsLost: "the answer is lost",
  SyncEnds: "the sync ends",
  YouChoose: "you choose",
  YourChoiceIsSent: "your choice is sent",
  ServerKnowsTheChangeID: "the server has already taken that change ID",
  YourLaterEditIsSent: "your later edit is sent",
  NothingLeftToDo: null,
  YourChoiceClashes: "your choice clashes with a newer name",
})[action];
