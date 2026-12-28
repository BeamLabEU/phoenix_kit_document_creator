defmodule PhoenixKitDocumentCreator.Workers.TemporaryFilesCleanup do
  @moduledoc """
  Nightly job of `PhoenixKitDocumentCreator.TemporaryFiles.cleanup/1`,
  scheduled by the module's `oban_crons/0`. Does nothing until a period is set.
  """

  use Oban.Worker,
    queue: :default,
    max_attempts: 3,
    unique: [period: 3600, states: :incomplete]

  alias PhoenixKitDocumentCreator.TemporaryFiles

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    case TemporaryFiles.cleanup() do
      {:error, reason} -> {:error, reason}
      _done -> :ok
    end
  end
end
