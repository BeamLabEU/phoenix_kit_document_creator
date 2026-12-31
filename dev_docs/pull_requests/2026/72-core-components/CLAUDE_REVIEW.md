# PR #72: core's shared pieces: migration reader and components (Claude)

Author: mdon. Reviewed at `4cdd3d7`, **while the PR was still open**, against
the released core 3.15.0 (Hex), which carries everything the PR waited for. It
includes #71, which was closed in its favour. Merged into `main` with the fixes
below in the commit that follows the merge, together with the core floor.

The migration chain reads its version, checks the prefix and guards constraints
through core's `PhoenixKit.Migrations.ModuleChain`; the sortable lists, the two
raw modals, the selects, `blank_to_nil` and the date format move to core.

## Verdict

Good to merge. The reader change removes a real risk; the rest needed small
fixes.

## What was verified

- **The reader answers as before for every marker form**, and raises when the
  catalog cannot be read. The PR described the raise but had no test for it;
  one is added.
- **The wrapped selects keep their names, values and events**, and every form
  around them is unchanged.
- **The lists send the same events with the same ids.** Trashed lists render
  without the hook, as before. The selected category keeps its tint.
- **`Utils.Date.strftime/2` gives the same text** as the code it replaces:
  same month table, same padding.
- **`Values.blank_to_nil/1` is the same function** for strings and `nil`.

Not checked: the pages in a browser. Dragging, Esc and the look of the new
markup rest on core's own hooks and components.

## Findings

### BUG - MEDIUM: a label inside a label (fixed)

`ProjectDocumentsLive` already had the attach picker inside a `<label>`, and the
PR put the new `<label class="select">` into it. HTML does not allow that, and
which text names the field is up to the browser. The outer one is now a `<div>`
and the text a label with `for`. Tested.

### BUG - MEDIUM: the create dialog has no accessible name (fixed)

Core's `<.modal>` always renders `aria-labelledby="<id>-title"`, and puts that
id on its `:title` slot. This dialog has its own headings and no slot, so the
attribute pointed at nothing. Both headings now carry the id. Tested for both
steps.

### IMPROVEMENT - MEDIUM: the version is written by hand, read by core (fixed)

`up/1` and `down/1` still built the `COMMENT ON TABLE` text themselves while
core parses it. Both now go through `ModuleChain.version_comment/3`, with the
same marker options as the reader. The marker's format is the same.

### NITPICK: Esc is refused once after going back (fixed)

The close guard remembers that the form was typed into for as long as the dialog
is open. "Back" throws that input away, yet the next Esc on the first step was
still refused. `modal_back` now pushes `pk:dialog-saved`, which clears it.

### NITPICK: a test that could no longer fail (fixed)

The closed-dialog test looked for `modal-open`, a class the new markup never
has. It now looks for the `<dialog>`.

### NITPICK: `down/1`'s doc names an option it does not read (fixed)

It said `down(target: 1)`, which would roll back everything; the option is
`:version`. Older than the PR.

### NITPICK: `<ul>` / `<li>` became `<div>` (not changed)

Screen readers no longer announce the lists as lists. That is core's
`<.draggable_list>`, and belongs there.

## Core 3.15.0

- The floor is `>= 3.15.0 and < 4.0.0`: `ModuleChain`, `strftime/2`,
  `<.drag_handle>` and the `:empty` slot are not in 3.14.1. The
  `needs_unreleased_core` tag is gone, so the version tests run by default.
- **#69 and #70 were read again against it; nothing to change.** Core now
  writes out `states:` on every unique Oban worker for hosts on an old Oban
  schema. `TemporaryFilesCleanup` is deliberately not unique, so it is not
  affected.
- `expected_schema.ex` is not regenerated: the chain builds the same tables, and
  the manifest test passes. Core's generator now writes a shorter file, which
  the next chain version will pick up.
- `mix.lock` still held `comeonin`, unused since the lock moved to
  `bcrypt_elixir` 4, and `mix precommit` failed on it. Removed.

## Gate

On the merge with the fixes, against core 3.15.0 from Hex, every step of
`mix precommit` passes, run in parallel rather than through the alias: compile
with warnings as errors, unused lock entries, `hex.audit`, format, credo,
dialyzer, and the suite in four partitions on separate databases. 1213 tests, 0
failures, 1 skipped. `mix gettext.extract --check-up-to-date` passes too.
