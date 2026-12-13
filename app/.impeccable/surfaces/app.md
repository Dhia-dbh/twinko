# Surface: TwinKO app (home → review → confirm)

Mode: **Operate.** The visitor's success is clearing every group quickly and deleting only what they meant to.

## Direction contract

**THESIS**
- The photos are the interface.
- The group fills the screen, and each decision is one tap.
- Refuses the category default: a dense gallery grid full of checkboxes and a long "select duplicates" list.

**OWN-WORLD**
- Material 3, themed from a single deep-teal seed ("keep" colour). System light and dark, with dark first-class.
- Neutral surfaces that recede behind photos, 12dp photo radius and Roboto type roles.
- Keep vs delete is shown by a filled check plus full opacity versus an outlined trash mark plus a dimmed, slightly shrunk tile. Never by colour alone.

**STORY**
- The user scans their gallery or a backup folder.
- They see one group at a time with the date and reason (burst, look-alike, copy).
- They tap the one to keep, or switch to "Keep several" and toggle.
- They watch the space-to-free total grow, then confirm once, and the photos go to the system trash.

**FIRST VIEWPORT (review)**
- Top app bar: close, "3 of 42" plus a "1.2 GB to free" subtitle, and undo.
- A centred segmented button: Keep one | Keep several.
- One line of group context.
- The photo grid takes the remaining height, with 2–3 columns of large tiles.
- Bottom bar:
  - "Keep all" text button on the left.
  - In "Keep several" mode: a filled "Keep N · Next" button on the right.
  - In "Keep one" mode: a hint "Tap the photo to keep".

**FORM**
- Material 3 single-task flow with a full-bleed content area and bottom action bar. List position 1 (the platform-native form).
- seed: none (pinned) — "UI, UX well done design that needs to be minimalistic".
- Signature interaction: in "Keep one" mode the tapped photo lifts and gains a check, the siblings dim and fall away, and the next group enters with a shared-axis horizontal transition (crossfade when animations are disabled).

**FINISH**
- "unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance"
