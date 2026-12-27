export const title = "A recipe edit whose answer is lost";
const none = (v) => Number(v.taken) >= 5;
export const state = (v) => {
  if (v.refused) return "Shown as turned down, though it is saved";
  if (v.sentTooLate) return "Sent after you took it back";
  if (v.edit === "done") return "Your edit is saved";
  if (v.edit === "takenBack") return "You took it back";
  if (!none(v)) return "Saved, and the phone hasn't heard";
  if (v.pc === "turnedDown") return "Turned down, the recipe is newer";
  return "Your edit waits";
};
export const group = (v) => (v.refused || v.sentTooLate ? "broken" : v.edit === "queued" ? "waiting" : "done");
export const colors = { broken: "orange", done: "teal", waiting: "blue" };
export const step = (action) => ({
  ChangedElsewhere: "the recipe changes elsewhere",
  SyncStarts: "a sync starts",
  ServerSavesIt: "the server saves it",
  ServerAnswersARepeat: "the server repeats its answer",
  ServerKnowsTheChangeID: "the server has taken that change ID for another request",
  ServerTurnsItDown: "the server turns it down",
  SentAgain: "it is sent again on top of the newer version",
  NotSentAgain: "it isn't sent again",
  PhoneHearsItIsSaved: "the phone hears it is saved",
  ConnectionDrops: "the connection drops",
  YouTakeItBack: "you take it back",
  NothingLeftToDo: null,
})[action];
