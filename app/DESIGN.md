---
name: TwinKO
description: A photographer's contact sheet, marked in grease pencil, for clearing look-alike photos.
colors:
  film: "#0F0F10"
  strip: "#1D1D1F"
  blank-frame: "#2A2A2C"
  paper: "#F4F1EA"
  ink: "#161616"
  muted-dark: "#A6A299"
  muted-light: "#5E5A52"
  hairline-dark: "#2E2E30"
  hairline-light: "#D6D0C4"
  edge-print: "#E8A33D"
  grease-pencil: "#E23B2E"
typography:
  headline:
    fontFamily: "Roboto, sans-serif"
    fontSize: "28px"
    fontWeight: 400
    lineHeight: 1.29
  body:
    fontFamily: "Roboto, sans-serif"
    fontSize: "16px"
    fontWeight: 400
    lineHeight: 1.5
  label:
    fontFamily: "Roboto, sans-serif"
    fontSize: "14px"
    fontWeight: 500
    lineHeight: 1.43
  figure:
    fontFamily: "JetBrains Mono, monospace"
    fontSize: "22px"
    fontWeight: 500
    lineHeight: 1.3
  edge-print:
    fontFamily: "JetBrains Mono, monospace"
    fontSize: "11px"
    fontWeight: 500
    lineHeight: 1.3
rounded:
  frame: "4px"
  control: "12px"
  strip-wide: "12px"
spacing:
  xs: "8px"
  sm: "12px"
  md: "20px"
  lg: "24px"
components:
  button-primary:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.film}"
    typography: "{typography.label}"
    rounded: "{rounded.control}"
    height: "56px"
  button-secondary:
    backgroundColor: "{colors.film}"
    textColor: "{colors.paper}"
    typography: "{typography.label}"
    rounded: "{rounded.control}"
    height: "48px"
  contact-strip:
    backgroundColor: "{colors.strip}"
    textColor: "{colors.edge-print}"
    typography: "{typography.edge-print}"
    padding: "14px 20px 12px"
  settings-row:
    textColor: "{colors.paper}"
    typography: "{typography.body}"
    padding: "12px 20px"
    height: "64px"
---

# Design System: TwinKO

## Overview

TwinKO's world is the photographer's contact sheet: a strip of film-black frames under a loupe, the keeper circled in red grease pencil, its twins struck through. The marks make the decision visible before anything is pressed, which is what the app does: it finds photos of the same moment and keeps the best one.

The chrome is quiet and neutral, so the photos and the two marks carry all the colour. Dark is the primary appearance (phones in the evening, one-handed); the light theme prints the same sheet on paper, with the strip itself staying film-black.

Built so far on the home screen (`lib/ui/home_screen.dart`, `lib/ui/contact_strip.dart`, theme in `lib/ui/brand.dart`). The review flow inherits the palette through the theme but keeps its own layout.

## Colors

### Primary
Paper `#F4F1EA` on film `#0F0F10` in dark, ink `#161616` on paper in light. The primary button is paper-on-black, never coloured.

### Neutral
Film `#0F0F10` ground, strip `#1D1D1F`, unexposed frame `#2A2A2C`. Muted text `#A6A299` (dark) / `#5E5A52` (light). Hairlines `#2E2E30` / `#D6D0C4`.

### Named Rules
- **Edge print only.** Amber `#E8A33D` is for frame numbers, strip legends and scan progress, nothing else.
- **The pencil marks only.** Red `#E23B2E` is the keep circle and the crosses. It never colours a button, a label or an error.

## Typography

Roboto for the interface. JetBrains Mono (bundled, OFL) for edge print and measured figures: bytes freed, group counts, model sizes.

### Hierarchy
Headline 28/400 for the screen's one title; body 16 for the subline in muted text; figures 22 mono over a 12 muted label; edge print 11 mono amber. Sentence case everywhere, no tracking, no italic.

## Layout

Phone: one column, 20 px side inset: review card, Up next as a row to swipe, then the last choice. At 900 px and wider: content capped at 1120, a top row of the review card and the last-choice panel at 5:3 sharing top and bottom edges (the card keeps its actions at the bottom, the panel its strip), then Up next across the full width as two complete rows of covers at least 128 wide. The app-bar title lines up with the content's left edge.

The strip always holds four frames at 3:4 so twins share one scale and baseline; empty slots are drawn as unexposed frames. It sits in a film-black panel (16 px radius, 20 px padding) in both themes, with its heading in paper.

## Elevation & Depth

Flat. Depth comes from the step between film and strip and from 1 px hairlines between rows. No shadows.

## Shapes

Frames 4 px; buttons, the wide strip and controls 12 px. On phones the strip is square-edged and full-bleed.

## Components

### Buttons
One primary action per state (56 px, paper fill): Continue review, Find similar photos or Scan again. Secondary actions are 48 px outlined with a hairline border, side by side.

### Settings rows
Title, one muted line of current value, and an underlined text action on the right (Change, Adjust, Allow). Detection opens a bottom sheet with the model choice and grouping slider.

### Contact strip (signature)
Frame numbers above each frame come from the file name's last digits. The grease-pencil loop draws itself round the keeper once (about 0.55 s, ease-out), then each cross strikes through and its frame dims by 40%. Under reduced motion the marks appear finished.

## Do's and Don'ts

### Do:
- Show real photos of the group on the home screen, at the same scale.
- Keep figures in mono with tabular digits and one byte format.
- In the review and full screen, show every photo at full opacity with no filter: state is size, outline and badges. Only the home strip dims a trashed frame, after its cross.
- Mark the keyboard cursor with a 2.5 px edge-print amber ring just outside the photo; hide it on any pointer press.

### Don't:
- Use amber or red outside edge print and the pencil marks.
- Add sprocket holes, film grain or other film costume; the marks and the black strip are enough.
- Put kickers, glyph icons or uppercase tracked labels in edge print.
