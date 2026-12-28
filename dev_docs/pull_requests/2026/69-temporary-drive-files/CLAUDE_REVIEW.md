# PR #69: a folder for temporary Drive files and their clean-up (Claude)

Author: timujinne. Reviewed at `27cd3ea`, **while the PR was still open**,
merged onto `main` at `ed64700` in a scratch worktree (no conflicts).

`upload_image_for_embedding/3` now uploads into a marked `temp` folder instead
of the Drive root. A nightly Oban job, idle until an admin sets a period,
permanently deletes marked files in that folder older than the period.

## Verdict

Good to merge, preferably with the `mark/1` fix below.

## What was verified (by reading, and by the suite against stubs)

- **Deletion is narrow.** The query requires the folder as parent, the mark,
  the age, and a non-folder type. A failed folder lookup or a failure on any
  page of the listing deletes nothing.
- **The path cannot collapse to the Drive root.** `folder_path/0` always ends
  in `temp`.
- **An unreadable period deletes nothing.** `days/0` reads the database, and
  core's `get_settings_direct/1` answers `%{}` on a database error.
- **The job is a no-op** with the module off, with no period, and with no
  account: `:not_configured` and `:deleted` are the atoms core returns.
- **Scheduling.** The locked core, 3.14.1, supports `oban_crons/0`.
- **Permission.** `save_temporary_files` goes through `settings_event/3`,
  behind the page's `document_creator.settings` check, and the denial test
  includes it.

Not checked: anything against a real Google Drive.

## Findings

### IMPROVEMENT - MEDIUM: `mark/1` relies on undocumented Drive behaviour (fix written, not on the PR branch)

The doc says "Drive takes the mark for a modification, so the period starts
here", but the request changes only `appProperties`. I found no statement in
Google's documentation that this moves `modifiedTime`, and did not test it. If
it does not, a host that marks a file older than the period loses it for good
at the next run. Uploads are not affected: they are new files.

The fix sends `modifiedTime` with the mark, so the behaviour no longer depends
on the answer:

```diff
diff --git a/lib/phoenix_kit_document_creator/temporary_files.ex b/lib/phoenix_kit_document_creator/temporary_files.ex
index ed40749..17113d6 100644
--- a/lib/phoenix_kit_document_creator/temporary_files.ex
+++ b/lib/phoenix_kit_document_creator/temporary_files.ex
@@ -75,15 +75,20 @@ defmodule PhoenixKitDocumentCreator.TemporaryFiles do
 
   @doc """
   Marks an existing file as temporary. It does not move the file: the
-  clean-up only looks into `folder_id/0`. Drive takes the mark for a
-  modification, so the period starts here.
+  clean-up only looks into `folder_id/0`. The file's `modifiedTime` is set to
+  now, so the period starts here however old the file is.
   """
   @spec mark(String.t()) :: :ok | {:error, term()}
   def mark(file_id) do
     with {:ok, id} <- GoogleDocsClient.validate_file_id(file_id),
          {:ok, %{status: status}} when status in 200..299 <-
            GoogleDocsClient.authenticated_request(:patch, "#{@files_url}/#{id}",
-             json: %{appProperties: app_properties()}
+             json: %{
+               appProperties: app_properties(),
+               # Drive does not document that a change of `appProperties` alone moves
+               # it, and an old file would then be deleted the same night.
+               modifiedTime: DateTime.to_iso8601(DateTime.utc_now())
+             }
            ) do
       :ok
     else
diff --git a/test/integration/temporary_files_test.exs b/test/integration/temporary_files_test.exs
index f0feb4a..68b91ee 100644
--- a/test/integration/temporary_files_test.exs
+++ b/test/integration/temporary_files_test.exs
@@ -85,16 +85,20 @@ defmodule PhoenixKitDocumentCreator.Integration.TemporaryFilesTest do
   end
 
   describe "mark/1" do
-    test "sets the mark and nothing else" do
+    test "sets the mark and starts the period, nothing else" do
       StubIntegrations.stub_request(:patch, "/files/doc-1", {:ok, %{status: 200, body: %{}}})
 
       assert TemporaryFiles.mark("doc-1") == :ok
       assert [{url, opts}] = requests(:patch)
       assert String.ends_with?(url, "/drive/v3/files/doc-1")
 
-      assert opts == [
-               json: %{appProperties: %{"phoenix_kit_document_creator" => "temporary"}}
-             ]
+      assert [json: %{modifiedTime: modified} = json] = opts
+      assert json.appProperties == %{"phoenix_kit_document_creator" => "temporary"}
+      assert map_size(json) == 2
+
+      # The period starts at the mark, however old the file is.
+      assert {:ok, modified, 0} = DateTime.from_iso8601(modified)
+      assert DateTime.diff(DateTime.utc_now(), modified) in 0..60
     end
 
     test "says when Drive refuses, and asks nothing for a bad id" do
```

### NITPICK: a run goes on after access is lost (not changed)

If access is withdrawn during a run, each remaining file (up to 1000) is still
tried, counted in `failed`, and the job returns `:ok`. Nothing is wrongly
deleted, and the next run fails at the folder lookup and is reported.

### NITPICK: `default.pot` has stale line references (not changed)

`mix gettext.extract --check-up-to-date` fails on the merged tree and passes on
`main`. Only `#:` references differ. Run
`mix gettext.extract --merge priv/gettext` after the merge.

### For the maintainer: the package now ships an Oban worker

`AGENTS.md` listed that as a deliberate non-feature and the PR rewrites the
line. The original reason was periodic sync, which this does not add, and the
worker is idle by default, so I see no objection. It remains your decision.

The limits the PR states (an old `temp` after a root change, parallel first
uploads, two installations sharing a folder) leave files behind or, for the
shared folder, apply the shorter period. They are documented and acceptable.

## Gate

`mix precommit` on the merged tree, both as submitted and with the `mark/1`
fix: exit 0, 1190 tests, 0 failures, 1 skipped.
