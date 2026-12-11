defmodule PhoenixKitDocumentCreator.Integration.ListEnabledLanguagesTest do
  # async: false — the language configuration is read through core's shared
  # settings cache.
  use PhoenixKitDocumentCreator.DataCase, async: false

  alias PhoenixKit.Modules.Languages
  alias PhoenixKitDocumentCreator.Documents

  setup do
    {:ok, _} = Languages.enable_system()
    :ok
  end

  defp name_of(code) do
    Enum.find_value(Documents.list_enabled_languages(), &(&1.code == code && &1.name))
  end

  test "two variants of a language keep their regions on any core" do
    {:ok, _} = Languages.add_language("en-GB")

    assert name_of("en-US") == "English (United States)"
    assert name_of("en-GB") == "English (United Kingdom)"
  end

  test "a lone variant takes the name core gives it" do
    expected =
      if Code.ensure_loaded?(Languages) and function_exported?(Languages, :display_name, 2),
        do: "English",
        else: "English (United States)"

    assert name_of("en-US") == expected
  end
end
