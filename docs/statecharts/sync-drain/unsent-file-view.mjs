export const title = "A change saved in a file that is shut or damaged";
export const state = (v) => {
  const change = { saved: "your change waits", sent: "your change is sent", aside: "your change is kept aside" }[v.change];
  if (v.app === "failed") return (v.stuck ? "Try Again didn't help, " : "We couldn't load your kitchen, ") + change;
  if (v.app === "open") return "Kitchen open, " + change + (v.told ? ", and the app says so" : "");
  const file = { good: "", shut: ", file shut", damaged: ", file damaged" }[v.file];
  return "App closed, " + change + file + (v.told ? ", notice waiting" : "");
};
export const group = (v) => (v.app === "failed" ? "stuck" : v.change === "saved" ? "waiting" : v.change === "aside" ? "aside" : "done");
export const colors = { stuck: "orange", aside: "purple", waiting: "blue", done: "teal" };
export const step = (action) => ({
  PhoneLocks: "the phone locks",
  PhoneUnlocks: "the phone unlocks",
  FileIsDamaged: "the file is damaged",
  YouOpenTheApp: "you open the app",
  YouTryAgain: "you try again",
  SyncSendsIt: "a sync sends it",
  YouSayOK: "you say OK",
  YouCloseTheApp: "you close the app",
})[action];
