# Product

<!-- impeccable:product-schema 1 -->

## Platform

adaptive

## Stack

Flutter (material_ui, Material 3) with ONNX Runtime (flutter_onnxruntime) for on-device models. One codebase for Android (first), Windows, Linux, then iOS.

## Users

- **Phone owners running out of storage.** They took several shots of the same moment (bursts, retakes, selfies) and want to keep the best one or a few, quickly and on the phone itself.
- **Desktop users cleaning photo backups.** Folders copied from phones, often with timestamps reset and GPS stripped, full of duplicates and near-duplicates.

## Product Purpose

TwinKO finds groups of photos that show the same scene and asks the user which to keep. Everything else goes to the system trash. Success means space freed with confidence and no regretted deletions.

## Positioning

- Runs fully on-device: no upload and no account.
- Uses capture time and GPS when they exist, and falls back to visual embeddings (MobileNetV4 on phones, DINOv2 on desktop) when backups have lost them.
- Review is built for speed: in "Keep one" mode, one tap per group.

## Operating Context

- On a phone, often one-handed, in short sessions over a library of thousands of photos.
- On desktop, over a chosen backup folder that may hold tens of thousands of files.
- The review loop is repeated dozens of times per session, so it must be fast and calm.

## Capabilities and Constraints

- Modes: **Keep one** (tap a photo to keep it and move to the next group) and **Keep several** (toggle photos, then Next). The user can switch between them at any time, even mid-group.
- Deletion goes to the system trash: Android 11+ trash (restorable for 30 days), the Recycle Bin on Windows, and gio trash on Linux, with a fallback folder.
- Three model tiers (Fast, Balanced, Accurate). Accurate is a ~350 MB on-demand download for desktop.
- HEIC cannot be analysed on desktop.

## Brand Commitments

- Name: **TwinKO**.
- Minimalist interface, at the user's request.

## Evidence on Hand

No testimonials, user counts or benchmarks exist yet. Don't invent any.

## Product Principles

1. Never delete without an explicit confirmation, and prefer recoverable deletion.
2. Photos are the interface: the chrome stays quiet and gets out of the way.
3. A decision is one gesture; undo is always one tap away.
4. Show the payoff (space freed) as the user goes.
5. Private by default: nothing leaves the device.

## Accessibility & Inclusion

- Targets Play Store quality: touch targets of at least 48dp.
- Selection state must be conveyed by more than colour.
- Screen-reader labels on photo tiles.
