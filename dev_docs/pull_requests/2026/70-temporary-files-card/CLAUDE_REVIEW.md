# PR #70: the Temporary files card: connection, wording, missing cron entry (Claude)

Author: mdon. Reviewed at `dd53912`, **while the PR was still open**, on top of
`main` at `bcc4d3b` in a scratch worktree (fast-forward, no conflicts).

The card is shown only with a connected Google account, says what really lands
in the folder, and warns when the nightly clean-up is not in the running Oban's
crontab (new `TemporaryFiles.cleanup_schedule/1`).

## Verdict

Good to merge, preferably with the fix below: without it the new warning is
false on web-only nodes.

## What was verified

- **The connection check matches the job.** `Integrations.connected?/1` is
  `get_credentials/1` answering `{:ok, _}`, which is what the job's requests
  need. The card is not hidden while the job can still delete.
- **The new text is true.** Nothing in `lib/` calls
  `upload_image_for_embedding/3`; only a host's own code does.
- **Every way to write the crontab is read.** `Oban.Config` turns `cron:`,
  top-level `crontab:` and `Oban.Plugins.Cron` into one plugin entry. Checked by
  running `cleanup_schedule/1` on the `cron:` and plugin forms; the PR's test
  covers `crontab:`.
- **Catalogues.** `et` and `ru` have both new strings, and
  `mix gettext.extract --check-up-to-date` passes.

Not checked: a real multi-node host, Oban Pro, or the page in a browser.

## Findings

### BUG - MEDIUM: a false "nothing is deleted" on a web-only node (fix written, not on the PR branch)

`plugins: false` is Oban's documented way to run a node without plugins while
another node runs the crontab. Oban normalises it to `plugins: []`, so
`cleanup_schedule/1` answers `:missing` there. `peer: false` with no plugins
does the same. The settings page is served by exactly such a node, and tells the
admin that nothing is deleted whatever the period, while the worker node may be
deleting files for good every night. Core's doctor passes `plugins: false` for
the same reason (`check_missing_cron/3`).

Reproduced: both configurations answered `:missing`. The fix answers `:unknown`
when the node's peer can never lead, which is what Oban makes of both options.
An entry that is present still reads `:scheduled`, and `plugins: []` on a node
that can lead still reads `:missing`. The PR's page test started Oban with
`peer: false` and expected the warning, so it now uses a peer that can lead.

```diff
diff --git a/lib/phoenix_kit_document_creator/temporary_files.ex b/lib/phoenix_kit_document_creator/temporary_files.ex
index 4341f1b..55fbcdd 100644
--- a/lib/phoenix_kit_document_creator/temporary_files.ex
+++ b/lib/phoenix_kit_document_creator/temporary_files.ex
@@ -107,7 +107,9 @@ defmodule PhoenixKitDocumentCreator.TemporaryFiles do
   @doc """
   Whether the nightly clean-up is in the crontab of the running Oban (`oban`,
   default `Oban`): `:scheduled`, `:missing`, or `:unknown` when that cannot be
-  told (Oban not running, or in a testing mode, which runs no plugins).
+  told: Oban is not running, is in a testing mode, which runs no plugins, or
+  leaves the crontab to another node (`plugins: false` or `peer: false`, as on
+  a web-only node).
 
   `mix phoenix_kit.update` writes the entry (`PhoenixKitDocumentCreator.oban_crons/0`);
   a host that never ran it, or took the entry out, deletes nothing whatever the
@@ -116,8 +118,12 @@ defmodule PhoenixKitDocumentCreator.TemporaryFiles do
   @spec cleanup_schedule(Oban.name() | Oban.Config.t()) :: :scheduled | :missing | :unknown
   def cleanup_schedule(oban \\ Oban)
 
-  def cleanup_schedule(%Oban.Config{testing: :disabled, plugins: plugins}) do
-    if Enum.any?(plugins, &cleanup_in_crontab?/1), do: :scheduled, else: :missing
+  def cleanup_schedule(%Oban.Config{testing: :disabled, plugins: plugins, peer: peer}) do
+    cond do
+      Enum.any?(plugins, &cleanup_in_crontab?/1) -> :scheduled
+      never_leads?(peer) -> :unknown
+      true -> :missing
+    end
   end
 
   def cleanup_schedule(%Oban.Config{}), do: :unknown
@@ -130,6 +136,11 @@ defmodule PhoenixKitDocumentCreator.TemporaryFiles do
     :exit, _ -> :unknown
   end
 
+  # Only the leader inserts cron jobs. Oban turns both `plugins: false` and
+  # `peer: false` into a peer that never leads.
+  defp never_leads?({_peer, opts}) when is_list(opts), do: opts[:leader?] == false
+  defp never_leads?(_peer), do: false
+
   defp cleanup_in_crontab?({_plugin, opts}) when is_list(opts) do
     opts
     |> Keyword.get(:crontab, [])
diff --git a/test/integration/temporary_files_test.exs b/test/integration/temporary_files_test.exs
index 4b8aa96..40081cc 100644
--- a/test/integration/temporary_files_test.exs
+++ b/test/integration/temporary_files_test.exs
@@ -341,6 +341,12 @@ defmodule PhoenixKitDocumentCreator.Integration.TemporaryFilesTest do
       assert TemporaryFiles.cleanup_schedule(oban_config(plugins: [])) == :missing
     end
 
+    test "unknown on a node that leaves the crontab to another one" do
+      for opts <- [[plugins: false, queues: false], [peer: false, plugins: []]] do
+        assert TemporaryFiles.cleanup_schedule(oban_config(opts)) == :unknown
+      end
+    end
+
     test "unknown in a testing mode, or with no Oban running" do
       assert TemporaryFiles.cleanup_schedule(oban_config(testing: :manual)) == :unknown
       assert TemporaryFiles.cleanup_schedule(:no_such_oban) == :unknown
diff --git a/test/phoenix_kit_document_creator/web/google_oauth_settings_live_test.exs b/test/phoenix_kit_document_creator/web/google_oauth_settings_live_test.exs
index 213ad71..e2cf2e7 100644
--- a/test/phoenix_kit_document_creator/web/google_oauth_settings_live_test.exs
+++ b/test/phoenix_kit_document_creator/web/google_oauth_settings_live_test.exs
@@ -545,7 +545,7 @@ defmodule PhoenixKitDocumentCreator.Web.GoogleOAuthSettingsLiveTest do
          testing: :disabled,
          queues: [],
          plugins: [],
-         peer: false,
+         peer: Oban.Peers.Isolated,
          notifier: Oban.Notifiers.Isolated,
          stager: false}
       )
```

### NITPICK: the advice does not cover every host (not changed)

`mix phoenix_kit.update` does not add back an entry the host commented out: core
reads that as declined. The new crontab also takes effect only after a restart.
The warning's first sentence, that nothing is deleted, is right in both cases,
and a longer text would need translating again.

### NITPICK: Oban Pro's DynamicCron (not changed)

Entries Pro keeps only in the database are not in the config, so such a host
could see the warning although the job runs. The installer writes the entry into
the config, so this needs a host that moved it by hand.

## Gate

With the fix, every step of `mix precommit` passes, run in parallel rather than
through the alias: compile with warnings as errors, unused lock entries,
`hex.audit`, format, credo, dialyzer, and the suite in three partitions on
separate databases. 1197 tests, 0 failures, 1 skipped.
