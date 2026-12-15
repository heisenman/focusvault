# Feedback

This folder is for notes, bug reports, screenshots and requests about FocusVault.
Claude reads everything here at the start of each work session and replies in the same file.

## How to add feedback (no tools needed)

1. On GitHub, open this `feedback` folder.
2. Click **Add file › Create new file** (for text) or **Add file › Upload files** (for screenshots or screen recordings).
3. Name text files `YYYY-MM-DD-short-topic.md`, for example `2026-12-20-matrix-drag-bug.md`.
   Starting from [`TEMPLATE.md`](TEMPLATE.md) helps.
4. Click **Commit changes**.

You need write access to commit directly; ask the repo owner to add you as a collaborator
(**Settings › Collaborators**). Without access, GitHub offers to fork and open a pull request
instead, which works too. You can also open an **Issue** on the repo.

## Status

Claude adds a **Response** section to each file and sets its status to one of:

- `open`: not looked at yet
- `in progress`
- `done` (and says which commit fixed it)
- `won't do` (with the reason)

Feedback that is done or won't-do is moved to `feedback/archive/`.
