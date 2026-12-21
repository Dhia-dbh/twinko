---
version: 1
slug: "lib-ui-home-screen-dart"
primary_target: "lib/ui/home_screen.dart"
related_targets: []
---

# Surface: TwinKO home

Mode: **Operate.** The visitor's success is picking up where they left off, or starting a scan, within a second of opening the app.

## Direction contract

**THESIS**
- Home shows the next group as a contact strip already marked in grease pencil: the choice is visible before anything is pressed.
- Refuses the category default: a settings form above a big button, or a storage gauge over a thumbnail grid.

**OWN-WORLD**
- A photographer's contact sheet. Film-black ground #0F0F10, sheet #1D1D1F, paper text #F4F1EA; light theme prints the sheet on paper (#F4F1EA ground, ink text).
- Amber #E8A33D is edge print only: frame numbers and strip legends. Grease-pencil red #E23B2E is only the keep circle and the cross marks.
- Roboto for the interface; JetBrains Mono for edge print and measured figures. Primary button is paper on black, never coloured.

**STORY**
- The user sees where the review stands (group N of M, space freed) and the next group's frames with the suggested keeper circled.
- They continue, browse all groups, or rescan; the source and detection settings sit below as quiet rows.

**FIRST VIEWPORT (home)**
- Logo bar. Heading "Group 3 of 5" with date and place.
- A full-width film strip: amber frame numbers above, up to four frames, keeper circled, siblings crossed, "to free" legend below.
- Mono stats (freed, groups done), paper "Continue review", then All groups | Scan again, then Photos and Detection rows. Desktop ≥ 880 wide: strip left, actions and settings in a 360 column right.

**FORM**
- Material 3 single-task home, contact sheet world from the grounded list position 1, picked by the user as IMPECCABLE'S PICK. seed:a6304f4824e74481
- Signature interaction: the grease-pencil circle draws itself around the keeper once on load, then the crosses strike through; instant under reduced motion.

**FINISH**
- "unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance"
