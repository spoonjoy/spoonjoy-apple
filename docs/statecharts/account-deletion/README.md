# Account deletion model

A TLA+ model, checked by TLC, of a cook who deletes their account while another cook signs in on the same device ([#912](https://github.com/spoonjoy/spoonjoy-apple/issues/912)). Ari asks to delete his account. Before the answer arrives he can sign out, Bea can sign in, each can leave one edit waiting to be sent, and a sync started for either can still be running.

| Rule | In your words |
|---|---|
| `TheAnswerSignsOutOnlyAri` | The answer about Ari's account never signs Bea out. |
| `BeasEditIsKept` | Bea's edit is waiting or sent, never gone. |
| `NothingOfADeletedAccountIsLeft` | Once the device knows Ari's account is deleted, his recipes and edits are gone from it and stay gone. |

- `Now.cfg`: the answer removes only what is kept for Ari, and nothing more is saved for him. Every rule holds.
- `Before.cfg`: the answer empties the device for whoever uses it. `TheAnswerSignsOutOnlyAri` breaks: Ari asks, Bea signs in, and the answer signs her out. `answeredAfterAnotherCookSignedIn` in `ChangesStayWithTheirCookTests` has that path as a test.
- `LatePagesSaved.cfg`: the answer removes only what is Ari's, but a sync of his that is still running may save its page afterwards. `NothingOfADeletedAccountIsLeft` breaks. `syncAfterDeletion` has that path as a test.

In the model the answer is dealt with in one step, and it leaves out photos, saved settings, a session the server has ended and a sign-out that is still running. `ChangesStayWithTheirCookTests` covers photos, settings, the sign-out and someone who signs in while the account is being cleared away.

Run it with Java and [`tla2tools.jar`](https://github.com/tlaplus/tlaplus/releases). `-deadlock` lets the story end:

```sh
java -cp tla2tools.jar tlc2.TLC -deadlock -config Now.cfg AccountDeletion.tla
```

With the change:

```mermaid
stateDiagram-v2
  asked: Ari has asked to delete his account
  bea: Bea uses the app, and Ari's answer is still to come
  out: Nobody is signed in, and nothing of Ari's is left
  kept: Bea still uses the app with everything she had, and nothing of Ari's is left
  [*] --> asked
  asked --> out: the answer arrives
  asked --> bea: Ari signs out and Bea signs in
  bea --> kept: the answer arrives
```
