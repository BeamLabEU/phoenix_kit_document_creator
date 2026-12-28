defmodule PhoenixKitDocumentCreator.Workers.TemporaryFilesCleanup do
  @moduledoc """
  Nightly job of `PhoenixKitDocumentCreator.TemporaryFiles.cleanup/1`,
  scheduled by the module's `oban_crons/0`. Does nothing while the module is
  switched off, no period is set, or no Google account is connected.
  """

  # Not `unique`: only the cron inserts it, and on an Oban schema older than the
  # library a unique insert fails with every other job of that minute
  # (`PhoenixKit.ObanSchema`).
  use Oban.Worker, queue: :default, max_attempts: 3

  alias PhoenixKitDocumentCreator.TemporaryFiles

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    if PhoenixKitDocumentCreator.enabled?(), do: cleanup(), else: :ok
  end

  defp cleanup do
    case TemporaryFiles.cleanup() do
      # No connected account; trying again would not connect one.
      {:error, reason} when reason in [:not_configured, :deleted] -> :ok
      {:error, reason} -> {:error, reason}
      _done -> :ok
    end
  end
end
