defmodule PhoenixKitDocumentCreator.TemporaryFiles do
  @moduledoc """
  Drive files nobody needs once a document is made, and their optional
  nightly clean-up.

  Google Docs takes an image by URL. For an image without a public URL of its
  own a host calls `GoogleDocsClient.upload_image_for_embedding/3`, which
  uploads it to Drive and opens it to anyone with the link. Docs then keeps its
  own copy and never reads the file again. These uploads go into one folder,
  `temp`, beside the templates and documents folders (`folder_id/0`), and
  each carries a mark: a Drive `appProperties` entry, which people do not see
  and which a copy of the file does not get.

  A host with throw-away files of its own (previews, say) creates them in
  `folder_id/0` and marks them with `mark/1`.

  ## Clean-up

  **Unset is the default and deletes nothing.** Once
  `document_creator_temporary_files_days` holds a whole number of days,
  `1..3650`, the nightly `Workers.TemporaryFilesCleanup` deletes **for good**
  (Drive's trash is skipped) every file that

    * lies directly in the temporary folder,
    * carries the mark, and
    * was last modified more than that many days ago.

  So a file a person put into the folder stays, and so does a temporary file
  somebody moved out of it to keep, any folder, and the images uploaded before
  the mark existed. The least is one day because a younger image may belong to
  a document being made right now. A stored value that is not such a number
  reads as unset.

  The folder is found by its path. After the root folder is changed, the
  `temp` of the old path is not cleaned any more; move or delete it by hand.
  """

  require Logger

  alias PhoenixKit.Settings
  alias PhoenixKitDocumentCreator.GoogleDocsClient
  alias PhoenixKitDocumentCreator.GoogleDocsClient.DriveWalker

  @days_key "document_creator_temporary_files_days"
  @max_days 3650
  # Drive deletes one file per request; what is left goes the next night.
  @max_per_run 1000
  @folder_name "temp"
  @mark {"phoenix_kit_document_creator", "temporary"}
  @files_url "https://www.googleapis.com/drive/v3/files"
  @cleanup_worker PhoenixKitDocumentCreator.Workers.TemporaryFilesCleanup

  @doc "The most days that can be set."
  @spec max_days() :: pos_integer()
  def max_days, do: @max_days

  # ── The folder and the mark ────────────────────────────────────────

  @doc "Path of the temporary folder in Drive, under the configured root folder."
  @spec folder_path() :: String.t()
  def folder_path do
    case GoogleDocsClient.get_folder_config() do
      %{root_name: ""} -> @folder_name
      %{root_path: "", root_name: name} -> "#{name}/#{@folder_name}"
      %{root_path: path, root_name: name} -> "#{path}/#{name}/#{@folder_name}"
    end
  end

  @doc "Drive id of the temporary folder, which is created when it is missing."
  @spec folder_id() :: {:ok, String.t()} | {:error, term()}
  def folder_id, do: GoogleDocsClient.ensure_folder_path(folder_path())

  @doc "The mark, as the `appProperties` of a file being created."
  @spec app_properties() :: %{String.t() => String.t()}
  def app_properties, do: Map.new([@mark])

  @doc """
  Marks an existing file as temporary. It does not move the file: the
  clean-up only looks into `folder_id/0`. The file's `modifiedTime` is set to
  now, so the period starts here however old the file is.
  """
  @spec mark(String.t()) :: :ok | {:error, term()}
  def mark(file_id) do
    with {:ok, id} <- GoogleDocsClient.validate_file_id(file_id),
         {:ok, %{status: status}} when status in 200..299 <-
           GoogleDocsClient.authenticated_request(:patch, "#{@files_url}/#{id}",
             json: %{
               appProperties: app_properties(),
               # Drive does not document that a change of `appProperties` alone moves
               # it, and an old file would then be deleted the same night.
               modifiedTime: DateTime.to_iso8601(DateTime.utc_now())
             }
           ) do
      :ok
    else
      {:ok, %{status: status}} ->
        Logger.warning("[DocumentCreator] mark as temporary failed | status=#{status}")
        {:error, :mark_failed}

      {:error, _} = err ->
        err
    end
  end

  # ── The setting ────────────────────────────────────────────────────

  @doc """
  Whether the nightly clean-up is in the crontab of the running Oban (`oban`,
  default `Oban`): `:scheduled`, `:missing`, or `:unknown` when that cannot be
  told: Oban is not running, is in a testing mode, which runs no plugins, or
  leaves the crontab to another node (`plugins: false` or `peer: false`, as on
  a web-only node).

  `mix phoenix_kit.update` writes the entry (`PhoenixKitDocumentCreator.oban_crons/0`);
  a host that never ran it, or took the entry out, deletes nothing whatever the
  period, and the settings page says so.
  """
  @spec cleanup_schedule(Oban.name() | Oban.Config.t()) :: :scheduled | :missing | :unknown
  def cleanup_schedule(oban \\ Oban)

  def cleanup_schedule(%Oban.Config{testing: :disabled, plugins: plugins, peer: peer}) do
    cond do
      Enum.any?(plugins, &cleanup_in_crontab?/1) -> :scheduled
      never_leads?(peer) -> :unknown
      true -> :missing
    end
  end

  def cleanup_schedule(%Oban.Config{}), do: :unknown

  def cleanup_schedule(oban) do
    if is_pid(Oban.whereis(oban)), do: cleanup_schedule(Oban.config(oban)), else: :unknown
  rescue
    _ -> :unknown
  catch
    :exit, _ -> :unknown
  end

  # Only the leader inserts cron jobs. Oban turns both `plugins: false` and
  # `peer: false` into a peer that never leads.
  defp never_leads?({_peer, opts}) when is_list(opts), do: opts[:leader?] == false
  defp never_leads?(_peer), do: false

  defp cleanup_in_crontab?({_plugin, opts}) when is_list(opts) do
    opts
    |> Keyword.get(:crontab, [])
    |> List.wrap()
    |> Enum.any?(fn
      {_expression, worker} -> worker == @cleanup_worker
      {_expression, worker, _job_opts} -> worker == @cleanup_worker
      _ -> false
    end)
  end

  defp cleanup_in_crontab?(_plugin), do: false

  @doc """
  After how many days a temporary file is deleted, `nil` for never. Reads the
  database, not the cache: a deletion must follow the period as last saved.
  """
  @spec days() :: pos_integer() | nil
  def days do
    with %{@days_key => stored} <- Settings.get_settings_direct([@days_key]),
         {:ok, days} <- parse_days(stored) do
      days
    else
      _ -> nil
    end
  end

  @doc """
  Stores the period: days as a number or as text a person typed, `nil` or
  blank for never. `opts` go to `PhoenixKit.Settings` (`:actor_uuid`,
  `:source`).
  """
  @spec put_days(pos_integer() | String.t() | nil, keyword()) ::
          {:ok, pos_integer() | nil} | {:error, :invalid_days | term()}
  def put_days(value, opts \\ []) do
    with {:ok, days} <- parse_days(value),
         {:ok, _setting} <-
           Settings.update_setting_with_module(
             @days_key,
             if(days, do: Integer.to_string(days), else: "off"),
             "document_creator",
             opts
           ) do
      {:ok, days}
    end
  end

  defp parse_days(nil), do: {:ok, nil}
  defp parse_days(days) when is_integer(days) and days in 1..@max_days, do: {:ok, days}

  defp parse_days(text) when is_binary(text) do
    case text |> String.trim() |> Integer.parse() do
      {days, ""} -> parse_days(days)
      _ -> if String.trim(text) == "", do: {:ok, nil}, else: {:error, :invalid_days}
    end
  end

  defp parse_days(_), do: {:error, :invalid_days}

  # ── The clean-up ───────────────────────────────────────────────────

  @doc """
  Deletes the temporary files that are past the period, see the module doc.

  At most #{@max_per_run} files a run. A file Drive refuses to delete is counted
  in `failed` and met again at the next run. `{:error, reason}` when Drive
  cannot be read: nothing is deleted then.
  """
  @spec cleanup(DateTime.t()) ::
          {:ok, %{deleted: non_neg_integer(), failed: non_neg_integer()}}
          | {:skipped, :off}
          | {:error, term()}
  def cleanup(now \\ DateTime.utc_now()) do
    case days() do
      nil -> {:skipped, :off}
      days -> now |> DateTime.add(-days, :day) |> DateTime.truncate(:second) |> delete_before()
    end
  end

  defp delete_before(cutoff) do
    with {:ok, folder_id} <- find_folder(),
         {:ok, files} <- DriveWalker.list_marked_files(folder_id, @mark, cutoff) do
      {deleted, failed} =
        files
        |> Enum.take(@max_per_run)
        |> Enum.split_with(&(GoogleDocsClient.delete_document(&1["id"]) == :ok))

      summary = %{deleted: length(deleted), failed: length(failed)}

      Logger.info(
        "[DocumentCreator] temporary files: deleted #{summary.deleted}, failed #{summary.failed}"
      )

      {:ok, summary}
    else
      {:error, :not_found} -> {:ok, %{deleted: 0, failed: 0}}
      {:error, _} = err -> err
    end
  end

  # Unlike `folder_id/0` it creates nothing: a clean-up has no use for an empty folder.
  defp find_folder do
    folder_path()
    |> String.split("/", trim: true)
    |> Enum.reduce_while({:ok, "root"}, fn name, {:ok, parent} ->
      case GoogleDocsClient.find_folder_by_name(name, parent: parent) do
        {:ok, id} -> {:cont, {:ok, id}}
        {:error, _} = err -> {:halt, err}
      end
    end)
  end
end
