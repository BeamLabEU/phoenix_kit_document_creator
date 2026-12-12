defmodule PhoenixKitDocumentCreator.Web.Helpers do
  @moduledoc """
  Cross-LiveView helpers for the Document Creator admin pages.
  """

  use Gettext, backend: PhoenixKitDocumentCreator.Gettext

  import Phoenix.Component, only: [assign: 2]

  alias PhoenixKitDocumentCreator.Paths
  alias PhoenixKitDocumentCreator.Taxonomy
  alias PhoenixKitWeb.PageHeading

  @doc """
  Sets the admin header's trail for a page under the module: the section
  is `Document Creator` linking to the landing page, `crumbs` are every
  level between it and this page (top down), and `title` names this page
  only — the bar draws the separators. The landing page itself sets
  `page_title` alone, with no section.
  """
  @spec assign_trail(Phoenix.LiveView.Socket.t(), String.t(), [map()]) ::
          Phoenix.LiveView.Socket.t()
  def assign_trail(socket, title, crumbs \\ []) do
    assign(socket,
      page_section: gettext("Document Creator"),
      page_section_path: Paths.index(),
      page_crumbs: crumbs,
      page_title: title
    )
  end

  @doc """
  The trail of an edit page. The section is the module's, as in
  `assign_trail/3`; `crumbs` lead up to the list the record is on, with no
  crumb for the record itself; and the record's `name` stands for the page
  through core's `PhoenixKitWeb.PageHeading.assign_edit/3`: the browser tab
  reads "Edit <name>", the header bar the name alone ("Untitled" for a blank
  one).

  Pass `path:` when the record has a page of its own; its name in the bar
  then links there.
  """
  @spec assign_edit_trail(Phoenix.LiveView.Socket.t(), String.t() | nil, [map()], keyword()) ::
          Phoenix.LiveView.Socket.t()
  def assign_edit_trail(socket, name, crumbs, opts \\ []) do
    socket
    |> assign(
      page_section: gettext("Document Creator"),
      page_section_path: Paths.index(),
      page_crumbs: crumbs
    )
    |> PageHeading.assign_edit(name, opts)
  end

  @doc "The crumb for the Categories list page."
  @spec categories_crumb() :: map()
  def categories_crumb, do: %{label: gettext("Categories"), path: Paths.categories()}

  @doc """
  The crumb for a category, named in `locale` the way the list page names
  it, linking to the Categories page with that category selected.
  """
  @spec category_crumb(struct(), String.t() | nil) :: map()
  def category_crumb(category, locale),
    do: %{label: Taxonomy.localized_name(category, locale), path: Paths.category(category.uuid)}

  @doc """
  The actor opts list to thread into context-fn calls: `[actor_uuid: uuid]`
  for a signed-in user, otherwise `[]` — see `PhoenixKitWeb.Actor.opts/1`.
  Pass-through into mutating `Documents.*` functions for activity-log
  attribution.
  """
  @spec actor_opts(Phoenix.LiveView.Socket.t()) :: keyword()
  defdelegate actor_opts(socket), to: PhoenixKitWeb.Actor, as: :opts

  @doc "The acting user's uuid, or `nil` — see `PhoenixKitWeb.Actor.uuid/1`."
  @spec actor_uuid(Phoenix.LiveView.Socket.t()) :: String.t() | nil
  defdelegate actor_uuid(socket), to: PhoenixKitWeb.Actor, as: :uuid
end
