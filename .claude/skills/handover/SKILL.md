---
name: handover
description: Finish a piece of work in this repository so that another session can continue from the files alone - which documentation page to update for which kind of change, what belongs in the untracked CLAUDE.local.md, how to check that no personal data entered tracked files, and the commit. Use at the end of every request that changed code, behaviour, the installed state of the Mac or a decision, when asked "dokumentiere das", "session beenden", "übergib das", and before any first push.
---

# Handing over

The next session has `CLAUDE.md`, `docs/`, the skills and `CLAUDE.local.md`. Nothing else: not this
conversation, not a memory, not a scratch folder.

## Where what goes

| What happened | Goes into |
|---|---|
| Behaviour of the app or the AirPlay path changed | `docs/pegel.md` or `docs/airplay.md`, the section that describes it |
| The driver changed | `docs/driver.md`: "What this fork carries", and the correction moves from "still open" to "what was done" with its result |
| Something was tried, with whatever result | `docs/testing.md` "What was checked" (date, how it was shown), or the limits of the page concerned |
| A new check, option or environment variable | `docs/testing.md`; the test script if it can run unattended |
| The owner decided something | `docs/roadmap.md` "Decided", with the date; the open item goes |
| New open work, or an item done | `docs/roadmap.md` |
| A mistake that cost time and can be made again | `docs/fork.md` "What went wrong, and what it taught" |
| A procedure that had to be explained twice | a skill in `.claude/skills/<name>/SKILL.md`, and its row in `CLAUDE.md` |
| Anything about the owner's Mac, home, accounts or habits; what was installed, started, replaced; what the owner was asked and has not answered | `CLAUDE.local.md` (history: one dated line per operation) |

Write for a reader who was not there: the fact, how it is known, and what follows. Leave out the story of
the session. When a fact stops being true, correct the line instead of adding a newer one beside it.

## Before the commit

    git status --short
    Pegel/tests/run-standin-tests.sh            # if the app's AirPlay code or its test modes changed
    bash tests/run-audio-wake-tests.sh && bash tests/run-audio-latency-tests.sh    # if the driver changed

Personal data stays out of tracked files. Check what you add:

    git diff --cached | grep -nE "192\.168\.|/Users/[a-z]+|Developer ID Application: " || echo clean

and look for the names listed in `CLAUDE.local.md` (devices at home, people), also transliterated and in
file names inside quoted logs (`git grep -i`). Screenshots that show device names are personal too. The bundle ID `net.gerdan.Pegel` is known and stays.

## The commit

In English: a subject that says what changed, a body that says why and how it was checked ("checked
against a stand-in", "seen with a real sender halted for a second", "not verified: needs …"). One topic per
commit. No amend, no rebase of existing commits. Push (`git push origin mg/fixes`) only when the owner
asked for it; the fork is public, so the check above comes first.

## The state of the Mac

Before you say you are done: one Pegel running (the version you mean), the default output and the driver's
target as before, the level as before, no sender or test processes left, nothing of yours in `/tmp` that
matters. Say in the final message what is running, what the owner has to do (with the exact command), what
was checked and what was not.
