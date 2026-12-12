defmodule PhoenixKitDocumentCreator.Web.AdminTrailTest do
  @moduledoc """
  The admin header trail of every Document Creator page — the assigns
  core's header bar draws: `page_section` (+ `_path`), `page_crumbs`,
  `page_title` and, on an edit page, `page_heading` (+ `_path`): the record's
  name the bar shows while the browser tab says "Edit <name>". The test
  layout has no bar, so the assigns are read off the LiveView process.
  """

  # Mounts the Documents and Settings pages, whose connected mount reads
  # Integrations — keep it clear of the StubIntegrations users.
  use PhoenixKitDocumentCreator.LiveCase, async: false

  alias PhoenixKitDocumentCreator.{Documents, Taxonomy}

  defp mount(conn, path) do
    {:ok, view, _html} = conn |> put_test_scope(fake_scope()) |> live(path)
    view
  end

  # {section, section_path, [{crumb label, crumb path}], title}
  defp trail(view) do
    assigns = :sys.get_state(view.pid).socket.assigns

    {assigns[:page_section], assigns[:page_section_path],
     Enum.map(assigns[:page_crumbs] || [], &{&1.label, &1[:path]}), assigns[:page_title]}
  end

  # {the name the bar shows in place of the title, the page it links to}
  defp heading(view) do
    assigns = :sys.get_state(view.pid).socket.assigns
    {assigns[:page_heading], assigns[:page_heading_path]}
  end

  defp taxonomy(_) do
    {:ok, cat} = Taxonomy.create_category(%{name: "Legal"})
    {:ok, type} = Taxonomy.create_type(%{name: "Contract", category_uuid: cat.uuid})

    {:ok, preset} =
      Documents.save_preset(%{
        name: "Standard bundle",
        scope_id: cat.uuid,
        created_by_uuid: Ecto.UUID.generate()
      })

    %{cat: cat, type: type, preset: preset}
  end

  @section {"Document Creator", "/en/admin/document-creator"}
  @categories {"Categories", "/en/admin/document-creator/categories"}

  # The category crumb opens the Categories list with that category selected.
  defp legal(cat), do: {"Legal", "/en/admin/document-creator/categories?category=#{cat.uuid}"}

  describe "lists" do
    test "the Documents list is the landing page: the module is the title, no section",
         %{conn: conn} do
      assert trail(mount(conn, "/en/admin/document-creator")) ==
               {nil, nil, [], "Document Creator"}

      assert trail(mount(conn, "/en/admin/document-creator/documents")) ==
               {nil, nil, [], "Document Creator"}
    end

    test "Templates and Categories carry the module as their section", %{conn: conn} do
      {section, section_path} = @section

      assert trail(mount(conn, "/en/admin/document-creator/templates")) ==
               {section, section_path, [], "Templates"}

      assert trail(mount(conn, "/en/admin/document-creator/categories")) ==
               {section, section_path, [], "Categories"}
    end
  end

  describe "forms" do
    setup :taxonomy

    test "category: Categories / New category; an edit is Categories / <category>, linked",
         %{conn: conn, cat: cat} do
      {section, section_path} = @section

      new = mount(conn, "/en/admin/document-creator/categories/new")
      assert trail(new) == {section, section_path, [@categories], "New category"}
      assert heading(new) == {nil, nil}

      edit = mount(conn, "/en/admin/document-creator/categories/#{cat.uuid}/edit")
      assert trail(edit) == {section, section_path, [@categories], "Edit Legal"}
      # The name links where the category crumb leads on the pages under it.
      assert heading(edit) == legal(cat)
    end

    test "type: the category links to its selection, an edit is titled by the type",
         %{conn: conn, cat: cat, type: type} do
      {section, section_path} = @section

      new = mount(conn, "/en/admin/document-creator/categories/#{cat.uuid}/types/new")
      assert trail(new) == {section, section_path, [@categories, legal(cat)], "New type"}
      assert heading(new) == {nil, nil}

      edit = mount(conn, "/en/admin/document-creator/types/#{type.uuid}/edit")
      assert trail(edit) == {section, section_path, [@categories, legal(cat)], "Edit Contract"}
      # Text: a type has no page of its own.
      assert heading(edit) == {"Contract", nil}
    end

    test "preset: the category links to its selection, an edit is titled by the preset",
         %{conn: conn, cat: cat, preset: preset} do
      {section, section_path} = @section

      new = mount(conn, "/en/admin/document-creator/categories/#{cat.uuid}/presets/new")
      assert trail(new) == {section, section_path, [@categories, legal(cat)], "New preset"}
      assert heading(new) == {nil, nil}

      edit = mount(conn, "/en/admin/document-creator/presets/#{preset.uuid}/edit")

      assert trail(edit) ==
               {section, section_path, [@categories, legal(cat)], "Edit Standard bundle"}

      assert heading(edit) == {"Standard bundle", nil}
    end
  end

  describe "settings" do
    test "the module settings page lives in Settings", %{conn: conn} do
      {:ok, view, _html} =
        conn |> put_test_scope(settings_scope()) |> live("/en/admin/settings/document-creator")

      assert trail(view) ==
               {"Settings", "/en/admin/settings", [], "Document Creator"}
    end
  end
end
