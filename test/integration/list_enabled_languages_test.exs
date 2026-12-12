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

  test "two variants of a language keep their regions" do
    {:ok, _} = Languages.add_language("en-GB")

    assert name_of("en-US") == "English (United States)"
    assert name_of("en-GB") == "English (United Kingdom)"
  end

  test "a lone variant shows without its region" do
    assert name_of("en-US") == "English"
  end

  test "a lone variant keeps its region when the site always shows regions" do
    {:ok, _} = Languages.set_always_show_region(true)

    assert name_of("en-US") == "English (United States)"
  end
end
