/*
 * phoenix_kit_document_creator — browser hooks.
 *
 * Hand-written, shipped as it is (no build step). Declared by
 * `PhoenixKitDocumentCreator.js_sources/0`, so core's `:phoenix_kit_js_sources`
 * compiler folds `window.PhoenixKitDocumentCreatorHooks` into the host's
 * `window.PhoenixKitHooks`.
 *
 * PhoenixKitDocumentCreatorPage: the documents page (`DocumentsLive`), mounted
 * on its hidden "silent refresh" button. It used to be an inline <script> in
 * the template, which a Content-Security-Policy without 'unsafe-inline'
 * blocks and which never ran when the page was reached by live navigation.
 *
 *   - "open-url" (push_event): opens the URL in a new tab.
 *   - "download-pdf" (push_event): saves the base64 PDF under its file name,
 *     through a Blob URL. A `data:` URL would carry the whole file in the
 *     link, and Chrome refuses URLs over 2 MB, so any PDF past ~1.5 MB (base64
 *     adds a third) failed to download there although the server allows 5 MB.
 *   - when the tab comes back after more than three seconds away (the user
 *     returns from Google Docs), clicks the button, whose `phx-click` asks the
 *     server for a silent refresh.
 */
(function () {
  "use strict";

  var AWAY_MS = 3000;
  // How long a PDF's Blob URL outlives its click. Revoked straight away, some
  // browsers (Firefox) cancel the download that has not started reading yet.
  var REVOKE_MS = 60000;

  function clickLink(attrs) {
    var a = document.createElement("a");
    for (var name in attrs) a[name] = attrs[name];
    document.body.appendChild(a);
    a.click();
    a.remove();
  }

  function pdfBlobUrl(base64) {
    var binary = atob(base64);
    var bytes = new Uint8Array(binary.length);
    for (var i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
    return URL.createObjectURL(new Blob([bytes], { type: "application/pdf" }));
  }

  var Page = {
    mounted: function () {
      var self = this;
      // Start "just hidden": a visible event with no preceding hidden (the
      // element re-created while the tab was away, a browser firing one on
      // load) must not read as "away longer than AWAY_MS" and click.
      var lastHidden = Date.now();

      this.handleEvent("open-url", function (payload) {
        clickLink({ href: payload.url, target: "_blank", rel: "noopener" });
      });

      this.handleEvent("download-pdf", function (payload) {
        var url = pdfBlobUrl(payload.base64);
        clickLink({ href: url, download: payload.filename });
        setTimeout(function () { URL.revokeObjectURL(url); }, REVOKE_MS);
      });

      this.onVisibility = function () {
        if (document.visibilityState === "hidden") {
          lastHidden = Date.now();
        } else if (document.visibilityState === "visible" && Date.now() - lastHidden > AWAY_MS) {
          self.el.click();
        }
      };
      document.addEventListener("visibilitychange", this.onVisibility);
    },

    destroyed: function () {
      if (this.onVisibility) document.removeEventListener("visibilitychange", this.onVisibility);
    }
  };

  window.PhoenixKitDocumentCreatorHooks = {
    PhoenixKitDocumentCreatorPage: Page
  };
})();
