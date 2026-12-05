# PR #66 and the 0.11.0 release range: review record (Claude)

**Scope:** everything since the last Hex release, `0.10.0..0d28d6b`. That is
PR #66 (`7eb0147`, the JS hook for Content-Security-Policy), the core floor
bump to 3.5.0 (`ecc4c14`), the follow-up fixes (`2ad0e51`), the lock-only PR
#67 and dependency updates, the README refresh (`e17d3c1`) and the
version bump (`0d28d6b`). `MISTRAL_REVIEW.md` and the PR #67 records are the
other agents' reviews. This one is mine.

## What was verified

- **Floor claims checked against the 3.5.0 Hex tarball.** 3.5.0 ships the
  `js_sources/0` callback (so `@impl` holds at the floor),
  `PhoenixKit.Modules.Languages`, `PhoenixKit.PubSubHelper`,
  `Dashboard.Tab.localized_label/1`, `TestSupport.PostgresPreflight` and
  `TestSupport.ModuleChainCheck`. That justifies every guard and test-helper
  exclusion the bump removed. 3.5.0 has neither `PhoenixKitWeb.CSP` nor the
  `:scope` key, so the feature detection in `Web.CSP` and the "older core
  ignores `scope:`" claim are both needed and correct.
- **`Web.CSP` mirrors core 3.10's API.** It uses `nonce/1` and
  `on_mount/4`, and the session key `"phoenix_kit_csp_nonces"` matches
  `PhoenixKitWeb.CSP.nested_session/1`.
- **`scope: :admin` is safe for this hook.** Core's docs say a stubbed hook
  misses `push_event`s sent before the admin bundle arrives. Every
  `open-url` / `download-pdf` push in `DocumentsLive` answers a
  `handle_event` started by a click, so the hook has mounted long before.
- **The bundle ships in the package.** Checked with `mix hex.build --unpack`:
  `priv/static/assets/phoenix_kit_document_creator.js` is there.
- **No new gettext msgids in the range.**

## Findings

### BUG - MEDIUM: PDFs over ~1.5 MB failed to download in Chrome (fixed)

`download-pdf` built the link as `data:application/pdf;base64,…`. Chromium
caps URLs at 2 MB, and base64 makes the payload a third larger than the PDF.
Any PDF between ~1.5 MB and the server's 5 MB `@max_pdf_push_bytes` cap was
pushed over the socket and then failed in the browser without any error
message. The bug predates this range (the old inline `<script>` did the
same), but #66 moved the code into a hook that has tests, so it is cheap to
fix here.

**Fix:** the hook decodes the base64 into a `Uint8Array` and downloads it
through `URL.createObjectURL(new Blob(…, {type: "application/pdf"}))`. It
revokes the URL 60 s later rather than at the click, because Firefox cancels
a download whose Blob URL is revoked before it starts reading. A Blob URL
used as an `<a download>` target is a navigation, not a fetch, so a nonce CSP
does not affect it. Tests in `test/js/page_hook.test.cjs`:

- the link is a `blob:` URL with the file name, and the Blob is typed
  `application/pdf`;
- the URL is revoked only when the deferred timer fires, not at the click;
- a payload with `0x00`, `0x80` and `0xff` bytes round-trips byte for byte.

The `AGENTS.md` TODO on the signed download endpoint now says Blob URL. That
TODO still stands: the socket push and the 5 MB cap are unchanged.

### IMPROVEMENT - MEDIUM: stale "core still creates the tables" wording (fixed)

Core 3.0 removed this module's DDL from its V135 baseline
(`PhoenixKit.Migrations.ModuleOwnedTables`: `last_core_version_touching_module_tables`
is 0). With the floor now 3.5.0, V3 *builds* the seven tables on a fresh
install rather than being a no-op re-statement. Three places still said core
creates them: `AGENTS.md` (the Database section and the V3 table row), the
`Migrations.Schema` moduledoc and V3 comment, and the `test_helper.exs`
comment on `ensure_current/2`. All three are corrected. This is wording
only, with no code change.

### NITPICK: stale preflight fallback in AGENTS.md (fixed)

The Testing section still described "falling back to a plain `start_link`
attempt on a core that predates" `PostgresPreflight`. `ecc4c14` removed that
branch, so the sentence is gone.

### NITPICK: `open-url` may hit popup blockers on slow Google calls (not changed)

`open-url` clicks a `target="_blank"` link from a `push_event`, outside the
user's gesture. Browsers allow it within the gesture's transient-activation
window (about 5 s in Chromium). A `create_template` / copy that takes longer
can be blocked. This predates the range, and the old inline script behaved the
same. Fixing it means opening the tab synchronously on click and navigating it
later. That changes the UX shape, so it is out of scope for a release review
and is only recorded here.

## Gate

`mix precommit` (run with `env -u MIX_OS_DEPS_COMPILE_PARTITION_COUNT`): see
`FOLLOW_UP.md` for the result.
