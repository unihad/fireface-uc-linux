# Publish as one public GitHub repo under GPL-2.0, without history

- **Status:** accepted (with the approval of the PR)
- **Date:** 2026-12-04, draft Claude Code

## Context

The Fireface UC support works (playback, capture, MIDI, mixer, scenes;
see README, "Stand"). It is to become open source. Until now the repo
is a private working copy on an internal Forgejo server, written in
German, with no license file and with setup steps for one machine
(e.g. a systemd service of the maintainer's machine, a card name
with the serial number).

Open questions were: where and in what form to publish, under which
license, with or without the Git history, in which language, and under
which repo name.

## Decision

1. **One public repo, no upstream patch now.** The driver is published
   as a standalone repo. Sending the patch to linux-sound stays
   deferred (TODO.md, item 9) and is not part of this release.
2. **Host: GitHub, organisation `unihad`.** The Forgejo repo stays the
   working copy; GitHub only receives the public state.
3. **License: GPL-2.0 for the whole repo** — kernel patch, scripts,
   tools and configuration. The patch changes `sound/usb` of Linux,
   which is GPL-2.0; one license for everything keeps it simple.
4. **Fresh state without Git history.** The first commit on GitHub is a
   cleaned export of the tree of `main` without internal paths
   (e.g. `todos/`). Each later release is one more export commit. The
   working copy keeps its full history. The export is built by a script
   in the repo.
5. **Repo language: English** for the public state — README, docs,
   decisions, code comments. New files get English names; existing
   file names may stay.
6. **Repo name: `fireface-uc-linux`** (`github.com/unihad/fireface-uc-linux`).
   It names the device and the platform and nothing else.
7. **"RME" and "Fireface" only as descriptive device names.** They are
   used to say which device the driver supports. No RME logo, no
   product images, no name that looks like an official RME product.
   The README states that the project is not affiliated with RME.

## Consequences

- The repo gets a `LICENSE` file (GPL-2.0) and an English README for
  outside users, without the machine-specific setup.
- An export script builds the public state; it aborts if an internal
  path or a private string is still in the tree.
- Before the push the installation is tested on the device using only
  the public README.
- An upstream submission later needs its own decision.
