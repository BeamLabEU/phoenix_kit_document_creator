defmodule PhoenixKitDocumentCreator.Integration.TemporaryFilesTest do
  # StubIntegrations is one named ETS table, see its moduledoc.
  use PhoenixKitDocumentCreator.DataCase, async: false

  import ExUnit.CaptureLog

  alias Oban.Cron.Expression
  alias PhoenixKit.Settings
  alias PhoenixKitDocumentCreator.GoogleDocsClient
  alias PhoenixKitDocumentCreator.TemporaryFiles
  alias PhoenixKitDocumentCreator.Test.StubIntegrations
  alias PhoenixKitDocumentCreator.Workers.TemporaryFilesCleanup

  @days_key "document_creator_temporary_files_days"

  setup do
    previous = Application.get_env(:phoenix_kit_document_creator, :integrations_backend)
    Application.put_env(:phoenix_kit_document_creator, :integrations_backend, StubIntegrations)
    StubIntegrations.reset!()
    StubIntegrations.connected!()

    on_exit(fn ->
      StubIntegrations.release!()

      if previous,
        do: Application.put_env(:phoenix_kit_document_creator, :integrations_backend, previous),
        else: Application.delete_env(:phoenix_kit_document_creator, :integrations_backend)
    end)

    :ok
  end

  defp set_folders(folders) do
    {:ok, _} =
      Settings.update_json_setting_with_module(
        GoogleDocsClient.folder_settings_key(),
        folders,
        "document_creator"
      )
  end

  # Answers `GET files` calls in turn: first the folder lookup, then the listings.
  defp stub_lists(responses) do
    {:ok, agent} = Agent.start_link(fn -> responses end)

    StubIntegrations.stub_request(:get, ~r{/drive/v3/files$}, fn ->
      Agent.get_and_update(agent, fn [next | rest] -> {{:ok, next}, rest} end)
    end)
  end

  defp page(files, token \\ nil),
    do: %{status: 200, body: %{"files" => files, "nextPageToken" => token}}

  defp requests(method),
    do: for({^method, url, opts} <- StubIntegrations.recorded_requests(), do: {url, opts})

  describe "folder_id/0" do
    test "is the temp folder beside the configured folders" do
      assert TemporaryFiles.folder_path() == "temp"

      set_folders(%{"folder_name_root" => "Site"})
      assert TemporaryFiles.folder_path() == "Site/temp"

      set_folders(%{"folder_path_root" => "clients/a", "folder_name_root" => "Site"})
      assert TemporaryFiles.folder_path() == "clients/a/Site/temp"

      # As for the other folders, a root path without a root name is not used.
      set_folders(%{"folder_path_root" => "clients/a", "folder_name_root" => ""})
      assert TemporaryFiles.folder_path() == "temp"
    end

    test "creates the folder when it is missing" do
      stub_lists([page([])])

      StubIntegrations.stub_request(
        :post,
        "/drive/v3/files",
        {:ok, %{status: 200, body: %{"id" => "new-temp"}}}
      )

      assert TemporaryFiles.folder_id() == {:ok, "new-temp"}
      assert [{_, opts}] = requests(:post)
      assert %{name: "temp", parents: ["root"]} = opts[:json]
    end
  end

  describe "mark/1" do
    test "sets the mark and starts the period, nothing else" do
      StubIntegrations.stub_request(:patch, "/files/doc-1", {:ok, %{status: 200, body: %{}}})

      assert TemporaryFiles.mark("doc-1") == :ok
      assert [{url, opts}] = requests(:patch)
      assert String.ends_with?(url, "/drive/v3/files/doc-1")

      assert [json: %{modifiedTime: modified} = json] = opts
      assert json.appProperties == %{"phoenix_kit_document_creator" => "temporary"}
      assert map_size(json) == 2

      # The period starts at the mark, however old the file is.
      assert {:ok, modified, 0} = DateTime.from_iso8601(modified)
      assert DateTime.diff(DateTime.utc_now(), modified) in 0..60
    end

    test "says when Drive refuses, and asks nothing for a bad id" do
      StubIntegrations.stub_request(:patch, "/files/doc-1", {:ok, %{status: 403, body: %{}}})

      capture_log(fn -> assert TemporaryFiles.mark("doc-1") == {:error, :mark_failed} end)
      assert TemporaryFiles.mark("") == {:error, :invalid_file_id}
      assert length(requests(:patch)) == 1
    end
  end

  describe "the period" do
    test "is unset by default" do
      assert TemporaryFiles.days() == nil
    end

    test "takes a number or typed text, and blank for never" do
      assert TemporaryFiles.put_days(1) == {:ok, 1}
      assert TemporaryFiles.days() == 1

      assert TemporaryFiles.put_days(" 30 ") == {:ok, 30}
      assert TemporaryFiles.days() == 30

      for blank <- ["", "  ", nil] do
        {:ok, 30} = TemporaryFiles.put_days(30)
        assert TemporaryFiles.put_days(blank) == {:ok, nil}
        assert TemporaryFiles.days() == nil
      end
    end

    test "can be cleared before it was ever set" do
      assert TemporaryFiles.put_days("") == {:ok, nil}
      assert TemporaryFiles.days() == nil
    end

    test "is read past the settings cache" do
      start_supervised!(%{id: :registry, start: {PhoenixKit.Cache.Registry, :start_link, []}})
      start_supervised!({PhoenixKit.Cache, name: :settings})
      {:ok, 7} = TemporaryFiles.put_days(7)
      assert Settings.get_setting_cached(@days_key) == "7"

      # As another node would do it: the cache of this one is not told.
      Repo.update_all(from(s in "phoenix_kit_settings", where: s.key == @days_key),
        set: [value: "off"]
      )

      assert Settings.get_setting_cached(@days_key) == "7"
      assert TemporaryFiles.days() == nil
    end

    test "refuses anything else and keeps what was stored" do
      {:ok, 7} = TemporaryFiles.put_days(7)

      for bad <- [0, -1, 3651, "0", "-3", "1.5", "7 days", "x", 1.0, true] do
        assert TemporaryFiles.put_days(bad) == {:error, :invalid_days}
      end

      assert TemporaryFiles.days() == 7
    end

    test "a damaged stored value reads as unset" do
      for damaged <- ["off", "true", "0", "-1", "9999", "1 day"] do
        {:ok, _} = Settings.update_setting(@days_key, damaged)
        assert TemporaryFiles.days() == nil, "#{inspect(damaged)} was read as a period"
      end
    end
  end

  describe "cleanup/1" do
    @now ~U[2026-06-15 03:25:00.123456Z]

    test "without a period asks Drive nothing" do
      assert TemporaryFiles.cleanup(@now) == {:skipped, :off}
      assert StubIntegrations.recorded_requests() == []
    end

    test "deletes what Drive lists as marked, in the folder and past the period, on every page" do
      {:ok, _} = TemporaryFiles.put_days(3)

      stub_lists([
        page([%{"id" => "temp-1"}]),
        page([%{"id" => "a"}], "p2"),
        page([%{"id" => "b"}])
      ])

      StubIntegrations.stub_request(:delete, "/files/", {:ok, %{status: 204, body: ""}})

      assert TemporaryFiles.cleanup(@now) == {:ok, %{deleted: 2, failed: 0}}

      assert [_folder, {_, first}, {_, second}] = requests(:get)

      assert first[:params][:q] ==
               "'temp-1' in parents and " <>
                 "appProperties has { key='phoenix_kit_document_creator' and value='temporary' } and " <>
                 "modifiedTime < '2026-06-12T03:25:00Z' and " <>
                 "mimeType != 'application/vnd.google-apps.folder' and trashed = false"

      assert second[:params][:pageToken] == "p2"

      assert Enum.map(requests(:delete), fn {url, _} -> Path.basename(url) end) == ["a", "b"]
    end

    test "a refused delete is counted and the rest go on" do
      {:ok, _} = TemporaryFiles.put_days(1)
      stub_lists([page([%{"id" => "temp-1"}]), page([%{"id" => "a"}, %{"id" => "b"}])])
      StubIntegrations.stub_request(:delete, "/files/a", {:ok, %{status: 403, body: %{}}})
      StubIntegrations.stub_request(:delete, "/files/b", {:ok, %{status: 204, body: ""}})

      capture_log(fn ->
        assert TemporaryFiles.cleanup(@now) == {:ok, %{deleted: 1, failed: 1}}
      end)
    end

    test "looks for the folder along the path and creates none" do
      {:ok, _} = TemporaryFiles.put_days(1)
      set_folders(%{"folder_name_root" => "Site"})
      stub_lists([page([%{"id" => "site-1"}]), page([])])

      assert TemporaryFiles.cleanup(@now) == {:ok, %{deleted: 0, failed: 0}}

      assert [{_, root}, {_, temp}] = requests(:get)
      assert root[:params][:q] =~ "name = 'Site'"
      assert temp[:params][:q] =~ "name = 'temp'"
      assert temp[:params][:q] =~ "'site-1' in parents"
      assert requests(:post) == []
    end

    test "leaves what is over the limit of a run for the next night" do
      {:ok, _} = TemporaryFiles.put_days(1)
      files = for n <- 1..1001, do: %{"id" => "f#{n}"}
      stub_lists([page([%{"id" => "temp-1"}]), page(files)])
      StubIntegrations.stub_request(:delete, "/files/", {:ok, %{status: 204, body: ""}})

      assert TemporaryFiles.cleanup(@now) == {:ok, %{deleted: 1000, failed: 0}}
    end

    test "deletes nothing when the folder or its files cannot be read" do
      {:ok, _} = TemporaryFiles.put_days(1)

      capture_log(fn ->
        stub_lists([%{status: 500, body: %{}}])
        assert {:error, _} = TemporaryFiles.cleanup(@now)

        StubIntegrations.reset!()
        StubIntegrations.connected!()

        stub_lists([
          page([%{"id" => "temp-1"}]),
          page([%{"id" => "a"}], "p2"),
          %{status: 500, body: %{}}
        ])

        assert {:error, :list_files_failed} = TemporaryFiles.cleanup(@now)
      end)

      assert requests(:delete) == []
    end
  end

  describe "the nightly job" do
    setup do
      {:ok, _} = PhoenixKitDocumentCreator.enable_system()
      :ok
    end

    test "is declared by the module, on a queue core has" do
      assert [{cron, TemporaryFilesCleanup}] = PhoenixKitDocumentCreator.oban_crons()
      assert {:ok, _} = Expression.parse(cron)
      assert Ecto.Changeset.get_field(TemporaryFilesCleanup.new(%{}), :queue) == "default"
    end

    test "does nothing while no period is set" do
      assert TemporaryFilesCleanup.perform(%Oban.Job{}) == :ok
      assert StubIntegrations.recorded_requests() == []
    end

    test "does nothing while the module is switched off" do
      {:ok, _} = TemporaryFiles.put_days(1)
      {:ok, _} = PhoenixKitDocumentCreator.disable_system()

      assert TemporaryFilesCleanup.perform(%Oban.Job{}) == :ok
      assert StubIntegrations.recorded_requests() == []
    end

    test "is not retried without a Google account" do
      {:ok, _} = TemporaryFiles.put_days(1)
      {:ok, _} = Settings.update_json_setting("document_creator_settings", %{})

      assert TemporaryFiles.cleanup() == {:error, :not_configured}
      assert TemporaryFilesCleanup.perform(%Oban.Job{}) == :ok
    end

    test "is not retried when the connection was deleted" do
      {:ok, _} = TemporaryFiles.put_days(1)
      StubIntegrations.stub_request(:get, "/drive/v3/files", {:error, :deleted})

      assert TemporaryFiles.cleanup() == {:error, :deleted}
      assert TemporaryFilesCleanup.perform(%Oban.Job{}) == :ok
    end

    test "cleans, and a run that could not read Drive is retried" do
      {:ok, _} = TemporaryFiles.put_days(1)
      stub_lists([page([%{"id" => "temp-1"}]), page([%{"id" => "a"}]), %{status: 500, body: %{}}])
      StubIntegrations.stub_request(:delete, "/files/a", {:ok, %{status: 204, body: ""}})

      assert TemporaryFilesCleanup.perform(%Oban.Job{}) == :ok
      assert [{_, _}] = requests(:delete)

      capture_log(fn ->
        assert {:error, _} = TemporaryFilesCleanup.perform(%Oban.Job{})
      end)
    end
  end

  describe "cleanup_schedule/1" do
    defp oban_config(opts),
      do: Oban.Config.new([repo: PhoenixKitDocumentCreator.Test.Repo] ++ opts)

    test "scheduled when a crontab names the worker, in either plugin name" do
      for plugin <- [Oban.Plugins.Cron, Oban.Cron] do
        config =
          oban_config(plugins: [{plugin, crontab: [{"25 3 * * *", TemporaryFilesCleanup}]}])

        assert TemporaryFiles.cleanup_schedule(config) == :scheduled
      end

      config = oban_config(crontab: [{"25 3 * * *", TemporaryFilesCleanup, max_attempts: 1}])
      assert TemporaryFiles.cleanup_schedule(config) == :scheduled
    end

    test "missing when the crontab does not name it, or there is none" do
      other =
        oban_config(
          plugins: [
            {Oban.Plugins.Cron, crontab: [{"0 * * * *", PhoenixKit.Activity.PruneWorker}]}
          ]
        )

      assert TemporaryFiles.cleanup_schedule(other) == :missing
      assert TemporaryFiles.cleanup_schedule(oban_config(plugins: [])) == :missing
    end

    test "unknown on a node that leaves the crontab to another one" do
      for opts <- [[plugins: false, queues: false], [peer: false, plugins: []]] do
        assert TemporaryFiles.cleanup_schedule(oban_config(opts)) == :unknown
      end
    end

    test "unknown in a testing mode, or with no Oban running" do
      assert TemporaryFiles.cleanup_schedule(oban_config(testing: :manual)) == :unknown
      assert TemporaryFiles.cleanup_schedule(:no_such_oban) == :unknown
    end
  end
end
