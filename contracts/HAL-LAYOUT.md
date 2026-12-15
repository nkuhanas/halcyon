# HAL-LAYOUT · Window placement

HAL-05 · Draft 0.1.0

Use the previously focused tiled leaf and its verified pre-insertion rectangle. Split wide or square leaves left/right and tall leaves top/bottom. The pointer chooses the side for the new leaf. Preserve other branches, ignore floating dialogs and collapse only a vacated one-child branch.

On a 1500 × 960 desktop a first right split yields two 750 × 960 leaves. Splitting the right leaf toward its top yields two 750 × 480 leaves on the right and an untouched left half. Compare frames allowing pixel rounding. Repeat with a nested neighbor, manual resize and a floating window during rapid focus changes.

Solo records the original tree and window identities. Restore only verified surviving siblings, without switching back over newer navigation. If a read fails, keep recovery data for a later attempt. An automatic full reflow fails qualification.
