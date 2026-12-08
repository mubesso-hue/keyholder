// The invite page. The code comes from the address: /invite/ABCD2345 (or
// /fr/invite/ABCD2345), or /invite?code=ABCD2345. Letters and digits only,
// at most 16, the same rule as the app.
(function () {
  var parts = location.pathname.split("/").filter(Boolean);
  var at = -1;
  for (var i = 0; i < parts.length; i++) {
    if (/^invite(\.html)?$/i.test(parts[i])) at = i;
  }
  var raw = (at >= 0 && parts[at + 1]) || new URLSearchParams(location.search).get("code") || "";
  var code = raw.toUpperCase().replace(/[^A-Z0-9]/g, "").slice(0, 16);

  var shown = document.getElementById("code");
  var open = document.getElementById("open");

  function each(selector, fn) {
    Array.prototype.forEach.call(document.querySelectorAll(selector), fn);
  }

  if (code) {
    shown.textContent = code;
    open.href = "keyholder://invite/" + code;
    open.removeAttribute("aria-disabled");
    // The language switch keeps the code.
    each("[data-invite-base]", function (a) {
      a.href = a.getAttribute("data-invite-base") + "/" + code;
    });
  } else {
    shown.textContent = shown.getAttribute("data-none");
    shown.classList.add("none");
  }
  each("[data-if-code]", function (el) { el.hidden = !code; });
  each("[data-if-no-code]", function (el) { el.hidden = !!code; });
})();
