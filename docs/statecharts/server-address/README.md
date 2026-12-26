# Server address model

A TLA+ model, checked by TLC, of how a kitchen on the cook's own Spoonjoy server moves from the server's word for itself (`local` or `production`) to its address ([#536](https://github.com/spoonjoy/spoonjoy-apple/issues/536)). It follows two unsent edits of one cook, one from Siri and one from the app, through an update and a sync that can stop at any point.

| Rule | In your words |
|---|---|
| `EveryEditIsKept` | An edit is waiting or sent, never gone. |
| `NoEditIsBothSentAndWaiting` | A sent edit doesn't wait to be sent again. |
| `KitchenIsWhereTheAppLooks` | Once the updated app syncs, the recipes show. |
| `NoEditIsStranded` | Once the updated app syncs, no edit is left where no sync sends it. |

- `Now.cfg`: a synced page also brings back the edits parked under the server's own word. Every rule holds.
- `Before.cfg`: it doesn't. `NoEditIsStranded` breaks: Siri queues an edit, the app updates, and the first sync parks the edit for good. `NativeQueueParkingTests` has that path as a test.

The model covers the app's own syncs and leaves out two things:

- **Order:** which edit is sent first. `NativeQueueParkingTests` checks that they go in the order they were made.
- **Siri's own sync:** if it read the server's word just before the app's first sync, it can file the kitchen back under that word. No edit is lost, and the app's next sync files it under the address again.

Run it with Java and [`tla2tools.jar`](https://github.com/tlaplus/tlaplus/releases). `-deadlock` lets the story end:

```sh
java -cp tla2tools.jar tlc2.TLC -deadlock -config Now.cfg ServerAddress.tla
```

With the change:

```mermaid
stateDiagram-v2
  old: Edits wait under the server's word and under its address
  new: All edits wait under the address
  sent: The server has every edit
  [*] --> old
  old --> new: the updated app's first sync files its page
  new --> sent: the same sync sends them
```
