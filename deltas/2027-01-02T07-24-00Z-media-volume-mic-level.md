# Volume in Halcyon Media and a microphone level for clips

- **Status:** applied
- **Owner decision:** 2027-01-01: "can you add a volume slider to halcyon media, and for the clipping, can you add a volume slider for my mic"
- **Authority:** the owner for both sliders. The 0 to 200% range, the arrow keys and where the sliders sit are an agent's choice
- **Base revision:** dde56bb
- **What:**
  - [Halcyon Media](../docs/phases/Media/README.md) has a volume slider beside its tools, and **↑** and **↓** change it. It is remembered, and affects playback only
  - The bar's clip card has a **Mic level** slider. See [Clipping](../docs/phases/SuiteUI/README.md#clipping)
- **Why:** the owner's request. Before, both followed the Mac's own levels
- **Effects:**
  - The microphone level is applied as the sound is mixed. Footage already held keeps its level, and a saved clip cannot be rebalanced. Keeping the microphone apart would need a second sound track, which the segmented buffer does not allow
  - The level is kept per desktop profile, like the microphone switch
- **Evidence:** the [clip check](../tests/capture/Clip.swift) turns the microphone down partway and measures the saved movie. The [media check](../tests/media/Checks.swift) covers the slider, keys, both ends and movies without sound. `tools/verify-media.sh`, `tools/verify-capture.sh` and `tools/verify-bar.sh` pass. No check uses a real microphone
- **Rollback:** revert this commit and redeploy Media, Capture and the bar
