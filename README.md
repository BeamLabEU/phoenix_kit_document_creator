# Document Creator

A [PhoenixKit](https://hex.pm/packages/phoenix_kit) module for document template management and PDF generation via Google Docs. Templates and documents live in Google Drive as Google Docs. Variables use `{{ placeholder }}` syntax and are substituted via the Google Docs API. PDF export uses the Google Drive export endpoint.

## Features

- **Google Docs as editor** — create and edit templates/documents directly in Google Docs
- **Template variables** — `{{ client_name }}`, `{{ date }}` placeholders auto-detected from document text
- **Document creation from templates** — copy a template, fill in variables via API, get a ready document
- **PDF export** — via Google Drive API (no local Chrome/binary dependency)
- **Thumbnail previews** — fetched from Google Drive API for listing cards
- **OAuth 2.0 integration** — connect a Google account in Admin > Settings

## Setup

### 1. Add the dependency

```elixir
# In parent app's mix.exs
{:phoenix_kit_document_creator, "~> 0.12"}
```

Run `mix deps.get`, then `mix phoenix_kit.update` to apply the module's
migration chain. Recompile the host so core's `:phoenix_kit_js_sources`
compiler picks up the module's hook bundle (see
[JavaScript and Content-Security-Policy](#javascript-and-content-security-policy)).

### 2. Enable the module

Start your app, go to **Admin > Modules**, enable **Document Creator**.

### 3. Connect Google Docs

1. Create a Google Cloud project with **Docs API** and **Drive API** enabled
2. Create an **OAuth 2.0 Client ID** (Web application type)
3. Go to **Admin > Settings > Integrations**, add a **Google** connection with
   the Client ID and Client Secret, and authorize the Google account.
   Credentials are stored encrypted by PhoenixKit Integrations; this module
   never stores them itself.
4. Go to **Admin > Settings > Document Creator**, pick that connection, and
   optionally change the Drive folder names and paths. The templates,
   documents and deleted folders are created in Drive on first use.

### Temporary files

Google Docs takes an image by URL. `GoogleDocsClient.upload_image_for_embedding/3`
gives it one: it uploads the image to Drive, into the folder `temp` beside the
templates and documents folders, readable by anyone with the link. Docs keeps
its own copy; the upload is not needed again.

**Admin > Settings > Document Creator > Temporary files** sets after how many
days these files are deleted for good. It is empty by default, and then nothing
is deleted. The nightly job runs on the host's Oban: `mix phoenix_kit.update`
adds it to the crontab (`oban_crons/0`), and until then nothing is deleted
either. It deletes only files marked as temporary that still lie in that folder.
If two installations use one Google account and the same root folder, the
shorter period counts for both. After the root folder is changed, the `temp` of
the old one is not cleaned any more: move or delete it by hand.

A host can have its own throw-away files cleaned the same way:

```elixir
alias PhoenixKitDocumentCreator.TemporaryFiles

{:ok, folder_id} = TemporaryFiles.folder_id()
# create the file in folder_id, then:
:ok = TemporaryFiles.mark(file_id)
```

### Prerequisites

- **Google Cloud project** — with Docs API and Drive API enabled
- **PhoenixKit >= 3.14.1, < 4.0.0** — provides the Module behaviour, Settings API, Integrations, and admin layout

## Architecture

### How it works

```
Template (Google Doc with {{ variables }})
    |  copy via Drive API
    v
Document (Google Doc copy)
    |  replaceAllText via Docs API
    v
Document (variables filled in)
    |  export via Drive API
    v
PDF
```

1. **Templates** are Google Docs stored in a `/templates` folder in Drive. Variables like `{{ client_name }}` are auto-detected from the document text.
2. **Documents** are created by copying a template via the Drive API, then substituting variable values using the Docs API `replaceAllText` endpoint.
3. **PDF export** uses the Drive API file export endpoint — no local Chrome or binary dependencies needed.

### Google Drive as source of truth

All document content lives in Google Drive. The Phoenix app serves as a coordinator:
- Uses the Google connection authorized in PhoenixKit Integrations
- Lists files from Drive folders
- Handles variable detection and substitution via API
- Exports PDFs via Drive API
- Displays thumbnails fetched from Drive

### Dependencies

| Package | Purpose |
|---|---|
| `phoenix_kit` | Module behaviour, Settings API, admin layout, Routes |
| `phoenix_live_view` | Admin pages |
| `req` | HTTP client for Google Docs/Drive API |

## Admin Pages

Document Creator has three subtabs and a separate settings page.

| Page | Path | Description |
|---|---|---|
| **Document Creator** | `/admin/document-creator` | Landing page (redirects to first subtab) |
| **Documents** | `/admin/document-creator/documents` | List documents from Drive with thumbnails |
| **Templates** | `/admin/document-creator/templates` | Filter templates by category, type or language and edit their assignments |
| **Categories** | `/admin/document-creator/categories` | Manage categories, types and presets |
| **Document Creator settings** | `/admin/settings/document-creator` | Choose an authorized Google connection and configure Drive folders |

## Database Schema

Run `mix phoenix_kit.update` to apply Document Creator’s migration chain.
Version 3 creates the tables on fresh installations and adopts existing
tables from PhoenixKit 2.x.

### `phoenix_kit_doc_templates`

| Column | Type | Description |
|---|---|---|
| `uuid` | UUID (PK) | Auto-generated (UUIDv7) |
| `name` | string | Template name |
| `slug` | string | URL-safe identifier (unique, auto-generated from name) |
| `description` | text | Template description |
| `status` | string | `"published"`, `"trashed"`, `"lost"`, or `"unfiled"` |
| `google_doc_id` | string | Google Doc ID (partial unique index) |
| `path` | string | Human-readable Drive path (e.g. `"documents/order-1/sub-4"`) |
| `folder_id` | string | Drive folder ID of the file's current parent |
| `variables` | jsonb | Array of variable definitions detected in the template |
| `language` | string | Optional BCP-47 code, such as `en-US`. Display names follow the site's language settings. |
| `config` | jsonb | Configuration (e.g., paper_size) |
| `thumbnail` | text | Base64 data URI for preview |
| `category_uuid` | UUID (FK) | **Deprecated** — mirror of the primary membership (see below) |
| `type_uuid` | UUID (FK) | **Deprecated** — the primary membership's group (see below) |
| `content_html` / `content_css` / `content_native` | mixed | Legacy columns — no longer populated |

> **Deprecated taxonomy columns — do not drop.** As of migration chain **V2**,
> a template's category/group membership is many-to-many, stored in
> `phoenix_kit_doc_template_taxonomy`. The `category_uuid` and `type_uuid`
> columns above are kept and kept populated as a backward-compatibility mirror
> of the *primary* membership (lowest `Category.position`) so the host-app consumer
> keeps working until it migrates to the join table. Both are stamped with a
> deprecation `COMMENT` in the database. **Do not drop them without a
> coordinated host-app migration** — a later chain version removes them once the host app
> reads memberships directly.

### `phoenix_kit_doc_template_taxonomy` (V2)

Many-to-many join between a template and its `(category, group)` memberships.
Source of truth for template categorisation.

| Column | Type | Description |
|---|---|---|
| `uuid` | UUID (PK) | Auto-generated |
| `template_uuid` | UUID (FK) | → `phoenix_kit_doc_templates` (ON DELETE CASCADE) |
| `category_uuid` | UUID (FK) | → `phoenix_kit_doc_categories` (ON DELETE CASCADE) |
| `type_uuid` | UUID (FK, nullable) | Optional group → `phoenix_kit_doc_types` (ON DELETE SET NULL) |

Unique `(template_uuid, category_uuid)` — one group per category per template.

> **Rollback warning.** This table is the source of truth for template
> categorisation. Rolling the module chain back past V2 (`down(target: 1)`)
> **drops it and loses all multi-category data** — only the single legacy
> mirror binding per template survives. A later `up` re-backfills from that one
> column, not from the (now-gone) memberships.

### `phoenix_kit_doc_documents`

| Column | Type | Description |
|---|---|---|
| `uuid` | UUID (PK) | Auto-generated (UUIDv7) |
| `name` | string | Document name |
| `status` | string | `"published"`, `"trashed"`, `"lost"`, or `"unfiled"` |
| `google_doc_id` | string | Google Doc ID (partial unique index) |
| `path` | string | Human-readable Drive path |
| `folder_id` | string | Drive folder ID of the file's current parent |
| `template_uuid` | UUID (FK) | Template this was created from (optional) |
| `variable_values` | jsonb | Map of variable values used during creation |
| `config` | jsonb | Configuration |
| `thumbnail` | text | Base64 data URI for preview |
| `created_by_uuid` | UUID | Optional FK to users |
| `content_html` / `content_css` / header/footer cols | mixed | Legacy columns — no longer populated |

### `phoenix_kit_doc_headers_footers`

Legacy table — headers and footers are now handled natively by Google Docs.
Retained for migration compatibility; a future migration will drop it.

## Context API

The module exposes three layers. See `AGENTS.md` for the full breakdown; the
quick reference below covers the most common calls.

### `PhoenixKitDocumentCreator.Documents` — combined Drive + DB

Reads go to the local DB (fast); writes go to Drive first then DB. Mutating
functions accept `opts` with `:actor_uuid` for activity logging.

```elixir
# Listing (DB-only, no Drive round-trip)
Documents.list_templates_from_db()
Documents.list_documents_from_db()
Documents.list_trashed_templates_from_db()
Documents.list_trashed_documents_from_db()

# Sync (recursive walker — picks up files nested in subfolders too)
Documents.sync_from_drive()

# Create
Documents.create_template("Invoice Template", actor_uuid: uid)
Documents.create_document("Blank Doc", actor_uuid: uid)

# Create a document from a template, optionally into a subfolder you manage
Documents.create_document_from_template(template_file_id, %{"client" => "Acme"},
  name: "Acme Contract",
  parent_folder_id: sub_folder_id,   # optional — defaults to managed documents root
  path: "documents/order-1/sub-4",   # optional — human-readable path
  actor_uuid: uid
)

# Register a Drive file your own code created (no Drive calls — DB-only upsert)
Documents.register_existing_document(%{
  google_doc_id: doc_id,
  name: "Invoice",
  template_uuid: tpl_uuid,
  variable_values: vars,
  folder_id: sub_folder_id,
  path: "documents/order-1/sub-4"
}, actor_uuid: uid)

Documents.register_existing_template(%{google_doc_id: gid, name: "Tpl"})

# Delete (soft — moves to the deleted folder)
Documents.delete_document(file_id, actor_uuid: uid)
Documents.delete_template(file_id, actor_uuid: uid)
Documents.restore_document(file_id, actor_uuid: uid)
Documents.restore_template(file_id, actor_uuid: uid)

# Unfiled resolution (file found outside the managed tree)
Documents.move_to_templates(file_id, actor_uuid: uid)
Documents.move_to_documents(file_id, actor_uuid: uid)
Documents.set_correct_location(file_id, actor_uuid: uid)

# Variable detection on a template
Documents.detect_variables(file_id)  # {:ok, %{text: ["client_name", "date"], image: []}}

# PDF export
Documents.export_pdf(file_id, name: "Acme Contract", actor_uuid: uid)

# Folder helpers (cached via Settings, lazy-discovered on first access)
Documents.get_folder_ids()
Documents.refresh_folders()
Documents.templates_folder_url()
Documents.documents_folder_url()

# PubSub — broadcast {:files_changed, self()} on "document_creator:files"
# topic. Bulk callers passing `emit_pubsub: false` to the register functions
# should call this once at the end to resync connected admin LiveViews.
Documents.broadcast_files_changed()
```

### `PhoenixKitDocumentCreator.Errors` — error atom dispatcher

Context and client functions return `{:error, :atom}` tuples — never raw
strings. Translate at the UI / API boundary via `Errors.message/1`, which
returns gettext-wrapped strings from the module's own backend,
`PhoenixKitDocumentCreator.Gettext` (catalogues in `priv/gettext`: `en`, `et`, `ru`):

```elixir
case Documents.create_template("Invoice", actor_uuid: uid) do
  {:ok, template} -> ...
  {:error, reason} ->
    flash = PhoenixKitDocumentCreator.Errors.message(reason)
    put_flash(socket, :error, flash)
end
```

Atoms that flow out of the public API: `:templates_folder_not_found`,
`:documents_folder_not_found`, `:invalid_parent_folder_id`,
`:invalid_google_doc_id`, `:missing_google_doc_id`, `:missing_name`,
`:not_found`, `:file_trashed`, `:invalid_file_id`, `:no_doc_id`,
`:no_thumbnail`, `:create_document_failed`, `:create_folder_failed`,
`:folder_search_failed`, `:move_failed`, `:copy_failed`,
`:pdf_export_failed`, `:thumbnail_link_failed`, `:thumbnail_fetch_failed`,
`:list_files_failed`, `:get_file_parents_failed`, `:sync_failed`,
`:max_depth_exceeded`. Every atom has a literal `gettext("…")` clause in
`Errors.message/1`; unknown atoms fall through to `inspect/1`.

### `PhoenixKitDocumentCreator.GoogleDocsClient` — direct Drive + Docs API

OAuth credentials and token refresh live in `PhoenixKit.Integrations` under
the `"google"` provider; this module delegates authentication there.

The active connection is stored as the integration row's **uuid** in
`document_creator_settings.google_connection`. `active_integration_uuid/0`
is the read accessor; `migrate_legacy/0` (the `PhoenixKit.Module` boot
callback) handles two kinds of pre-uuid data on upgrade:

1. The legacy `document_creator_google_oauth` settings key with locally-
   stored OAuth tokens, migrated into a real `PhoenixKit.Integrations`
   row under `"google:default"`. After a successful migration the
   plaintext secrets in the legacy key are wiped (the row is reset to
   `%{}`) so they don't survive the move to encrypted Integrations
   storage.
2. Name-string `google_connection` references (`"google"` /
   `"google:my-name"`) from before the uuid switch, rewritten in place
   to the matching row's uuid.

Lazy on-read promotion in `active_integration_uuid/0` covers any
record the boot pass missed — first request after upgrade rewrites the
setting transparently. Host apps trigger boot migration via
`PhoenixKit.ModuleRegistry.run_all_legacy_migrations/0` from
`Application.start/2`; if you never call it, the lazy path keeps things
working at the cost of one extra Settings round-trip per affected
request.

```elixir
GoogleDocsClient.connection_status()             # {:ok, %{email: ...}} | {:error, reason}
GoogleDocsClient.get_credentials()               # {:ok, creds} | {:error, :not_configured}

# Folders
GoogleDocsClient.find_folder_by_name(name, opts)
GoogleDocsClient.create_folder(name, opts)
GoogleDocsClient.find_or_create_folder(name, opts)
GoogleDocsClient.ensure_folder_path("a/b/c", opts)
GoogleDocsClient.discover_folders()              # resolves all four managed folders
GoogleDocsClient.list_subfolders(parent_id)      # paginated, alphabetical
GoogleDocsClient.list_folder_files(folder_id)    # paginated; direct children only
GoogleDocsClient.get_folder_url(folder_id)

# Files
GoogleDocsClient.create_document(title, parent: folder_id)
GoogleDocsClient.copy_file(src_id, new_name, parent: folder_id)
GoogleDocsClient.move_file(file_id, to_folder_id)
GoogleDocsClient.export_pdf(file_id)             # {:ok, pdf_binary}
GoogleDocsClient.fetch_thumbnail(file_id)        # {:ok, "data:image/png;base64,..."}
GoogleDocsClient.file_status(file_id)            # {:ok, %{trashed: bool, parents: [id]}}
GoogleDocsClient.file_location(file_id)          # {:ok, %{folder_id, path, trashed}}
GoogleDocsClient.get_edit_url(file_id)

# Docs
GoogleDocsClient.get_document(doc_id)
GoogleDocsClient.get_document_text(doc_id)
GoogleDocsClient.batch_update(doc_id, requests)
GoogleDocsClient.replace_all_text(doc_id, %{"var" => "value"})
```

### `PhoenixKitDocumentCreator.GoogleDocsClient.DriveWalker` — paginated + recursive traversal

Canonical paginated listing primitive. `list_folder_files/1` and
`list_subfolders/1` on the parent client delegate here.

```elixir
alias PhoenixKitDocumentCreator.GoogleDocsClient.DriveWalker

DriveWalker.list_files(folder_id)                # {:ok, [file_map]} — paginated
DriveWalker.list_folders(folder_id)              # {:ok, [folder_map]} — paginated, alphabetical

# BFS the whole tree — returns every descendant folder and every Google Doc
# in any of them, each file annotated with its owning `folder_id` and the
# resolved human-readable `path`.
DriveWalker.walk_tree(root_folder_id,
  root_path: "documents",   # caller-supplied path to anchor descendants at
  max_depth: 20             # defensive cap; root is depth 0
)
```

## Variable System

Both `{{ variable_name }}` and `{{variable_name}}` match the same text variable.
For images, use `{{ image: logo }}` or `{{ images: photos }}` for a list.

### Auto-detection

Variables are extracted from Google Doc text content via regex:

```elixir
PhoenixKitDocumentCreator.Variable.extract_variables("Dear {{ client_name }},")
# => %{text: ["client_name"], image: []}
```

### Type guessing

Variable types are guessed from names:

| Name contains | Guessed type |
|---|---|
| `date` | `:date` |
| `amount`, `price` | `:currency` |
| `description`, `notes` | `:multiline` |
| anything else | `:text` |

## Navigation (Paths Module)

All paths go through `PhoenixKit.Utils.Routes.path/1` via the centralized `Paths` module:

```elixir
alias PhoenixKitDocumentCreator.Paths

Paths.index()                  # /admin/document-creator
Paths.templates()              # /admin/document-creator/templates
Paths.documents()              # /admin/document-creator/documents
Paths.categories()             # /admin/document-creator/categories
Paths.settings()               # /admin/settings/document-creator
```

## PhoenixKit Module Integration

### Behaviour callbacks

| Callback | Value |
|---|---|
| `module_key` | `"document_creator"` |
| `module_name` | `"Document Creator"` |
| `version` | the package version from `mix.exs` |
| `permission_metadata` | Key: `"document_creator"`, icon: `"hero-document-text"` |
| `children` | `[]` |
| `admin_tabs` | 4 tabs (parent + documents + templates + categories) |
| `settings_tabs` | 1 tab (Google connection, Drive folders, temporary files) |
| `oban_crons` | the nightly clean-up of temporary files, off until a period is set |
| `css_sources` | `[:phoenix_kit_document_creator]` (Tailwind scan path) |
| `js_sources` | the hook bundle, see below |
| `route_module` | category / type / preset form sub-pages |
| `migration_module` | the module's own migration chain |

### JavaScript and Content-Security-Policy

The documents page's browser behaviour (opening a document in a new tab, the
PDF download, the silent refresh when you come back from Google Docs) is a
LiveView hook, `PhoenixKitDocumentCreatorPage`, in
`priv/static/assets/phoenix_kit_document_creator.js`. `js_sources/0` declares
it, and core's `:phoenix_kit_js_sources` compiler vendors it into the host's
JS when the host compiles; the host's root layout must load that JS, as
`mix phoenix_kit.install` / `mix phoenix_kit.update` set up. The bundle is
declared `scope: :admin`, so it rides the admin bundle instead of the script
every public page loads.

The module renders no inline `<script>`, `<style>` or `onclick=`-style handler,
so it works under a host's nonce Content-Security-Policy
(`script-src 'self' 'nonce-…'`).

### Permission

The module registers `"document_creator"` as a permission key, plus the
`"document_creator.settings"` sub-key for the settings page (Google connection,
Drive browsing, folders). Owner and Admin roles get access automatically.
Custom roles must be granted access via Admin > Roles.

## Project Structure

```
lib/
  phoenix_kit_document_creator.ex              # Main module (behaviour callbacks, tab registration)
  phoenix_kit_document_creator/
    documents.ex                               # Context: combined Drive + DB operations
    google_docs_client.ex                      # Google Docs + Drive API client (OAuth via Integrations)
    google_docs_client/
      drive_walker.ex                          # Paginated + recursive Drive traversal
    temporary_files.ex                         # Temporary Drive files and their clean-up
    variable.ex                                # Extract {{ variables }} and guess types
    paths.ex                                   # Centralized URL path helpers
    schemas/
      document.ex                              # Document schema
      header_footer.ex                         # Header/footer schema — legacy, deprecated
      template.ex                              # Template schema (with slug auto-gen)
    web/
      documents_live.ex                        # Landing page (templates + documents tabs)
      google_oauth_settings_live.ex            # OAuth settings page
      components/
        create_document_modal.ex               # Multi-step creation modal
```

## Development

### Code quality

```bash
mix format
mix credo --strict
mix dialyzer
```

### Running tests

```bash
# Unit tests only (no database needed)
mix test --exclude integration

# All tests (requires PostgreSQL)
createdb phoenix_kit_document_creator_test
mix test

# The JS hook's own tests (also run from `mix test` when node is installed)
node --test test/js/*.test.cjs

# The whole gate: compile, format, credo, dialyzer, tests
mix precommit
```

## License

MIT
