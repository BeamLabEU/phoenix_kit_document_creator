defmodule PhoenixKitDocumentCreator.Web.CSP do
  @moduledoc """
  The host's Content-Security-Policy nonce, read from core's
  `PhoenixKitWeb.CSP` (every core the pin admits, floor 3.10.0, ships it).
  This module is the one place that calls it, so a later core change to its
  API is absorbed here.

  The module renders no inline `<script>` or `<style>` today (the documents
  page's JS is a hook, shipped through `js_sources/0`). One added later takes
  the nonce from here:

      <style nonce={PhoenixKitDocumentCreator.Web.CSP.nonce(:style)}>
      "<style\#{PhoenixKitDocumentCreator.Web.CSP.attr(:style)}>…</style>"

  With no nonce on the page `nonce/1` is `nil` (HEEx renders no attribute)
  and `attr/1` is `""`.

  `ProjectDocumentsLive` is rendered by the projects hub with `live_render/3`,
  a process of its own on bare `Phoenix.LiveView`: its
  `on_mount(PhoenixKitDocumentCreator.Web.CSP)` restores the nonce the parent
  handed over in the session, for the core components it renders.

  Inline event handlers (`onclick="…"`) cannot take a nonce: the module
  renders none. `test/phoenix_kit_document_creator/web/csp_inline_tags_test.exs`
  enforces both rules.
  """

  alias PhoenixKitWeb.CSP, as: CoreCSP

  @type kind :: :script | :style

  @doc "The page's nonce for `kind`, or `nil` when none is set."
  @spec nonce(kind) :: String.t() | nil
  def nonce(kind) when kind in [:script, :style], do: CoreCSP.nonce(kind)

  @doc ~S' nonce="…" (with the leading space) for a tag written as a string, or "".'
  @spec attr(kind) :: String.t()
  def attr(kind) when kind in [:script, :style] do
    case nonce(kind) do
      value when is_binary(value) and value != "" -> ~s( nonce="#{Plug.HTML.html_escape(value)}")
      _ -> ""
    end
  end

  @doc false
  def on_mount(arg, params, session, socket), do: CoreCSP.on_mount(arg, params, session, socket)
end
