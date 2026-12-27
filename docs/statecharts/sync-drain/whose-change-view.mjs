export const title = "A change Ari made before any sync, on a device Bo uses too";
export const state = (v) => {
  if (v.change === "sent") return `Saved on the server as ${v.sentAs}`;
  if (v.change === "none") return "No change yet";
  return { "sign-in": "Waiting for Ari's sign-in", unknown: "Kept, nobody knows whose", Ari: "In Ari's queue", Bo: "In Bo's queue" }[v.change];
};
export const group = (v) => (v.change === "Bo" || v.sentAs === "Bo" ? "broken" : v.change === "sent" ? "done" : v.change === "none" ? "idle" : "waiting");
export const colors = { broken: "orange", done: "teal", waiting: "blue", idle: "tan" };
export const step = (action, from, to) => {
  switch (action) {
    case "AriMakesAChange": return "Ari makes a change";
    case "SyncNamesTheAccount": return `a sync names ${from.who}`;
    case "SyncSendsIt": return `the sync sends it as ${from.who}`;
    case "SignsIn": return `${to.who} signs in`;
    case "SignsOut": return `${from.who} signs out`;
    default: return action;
  }
};
