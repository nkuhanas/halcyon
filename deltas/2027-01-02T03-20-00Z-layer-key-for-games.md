# Let a game have the key that holds a chord layer

- **Status:** applied
- **Owner decision:** 2027-01-01. The owner asked for the game's look-around key, which is Alt, to work. The owner has not reviewed this remedy
- **Authority:** the owner's request, and the standing permission to deploy. The remedy is an agent's
- **Base revision:** 21f8ca8
- **What:** a `hold` rule in a keyboard map can `add` one sided modifier. The app in front then gets that key, while the layer's chords still work
- **Why:** a key could either hold a chord layer or reach the app. Sending Alt as an ordinary key would turn a second chord, pressed before Alt is released, into an Option chord in the next app
- **Effects:**
  - Nothing changes without such a rule. Maps that have one need this version of Input
  - Rules match as if the sent modifier were not there. Only the app that got the key sees it on later keys and clicks
  - The owner's private map uses it for one game, and passes one letter there that is otherwise the close chord
- **Limits:** if a chord leaves the game while the key is held, the game does not see its release. Whether the game accepts the key needs the owner's trial
- **Evidence:** `tools/verify-input.sh`, with new checks for both keyboards, switching apps with the key held, and both sides held. On the owner's map, 300,000 random steps in eight other apps gave the same results before and after
- **Rollback:** restore the previous private map first, then revert this change and redeploy Input
