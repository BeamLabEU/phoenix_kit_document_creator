defmodule PhoenixKitDocumentCreator.LanguageNamesTest do
  use ExUnit.Case, async: true

  alias PhoenixKitDocumentCreator.LanguageNames

  # Stands in for a core with `Languages.display_name/2`.
  defmodule NewCore do
    def display_name(lang, opts), do: {:core, lang.code, opts}
  end

  # Stands in for a released core without it.
  defmodule OldCore do
    def get_enabled_languages, do: []
  end

  @en_us %{code: "en-US", name: "English (United States)"}

  describe "display_name/3" do
    test "asks core's display_name/2, passing the options through, when core has it" do
      assert LanguageNames.display_name(NewCore, @en_us, alongside: ["en-GB"]) ==
               {:core, "en-US", [alongside: ["en-GB"]]}
    end

    test "keeps the language's own name on a core without display_name/2" do
      assert LanguageNames.display_name(OldCore, @en_us, []) == "English (United States)"
    end

    test "falls back to the code when an old core's language has no name" do
      assert LanguageNames.display_name(OldCore, %{code: "xx", name: nil}, []) == "xx"
    end

    test "keeps the name when the languages module is not loaded at all" do
      assert LanguageNames.display_name(Elixir.NoSuchLanguagesModule, @en_us, []) ==
               "English (United States)"
    end
  end

  describe "display_name/2 against the core this suite is built with" do
    # `always_show_region: true` keeps the region on a new core without a
    # settings read; an old core keeps the name as it is. Both give the full name.
    test "a forced region gives the full name on either core" do
      assert LanguageNames.display_name(@en_us, always_show_region: true) ==
               "English (United States)"
    end
  end
end
