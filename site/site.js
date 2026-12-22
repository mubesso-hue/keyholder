// Fills every page in from config.js: the App Store button, the contact
// address and who publishes Keyholder. The words for each state are in the
// page itself (English or French); this file only picks which ones show.
//
//   data-store="label"        App Store button: gets the address and this label
//   data-store-link           link (Apple's badge) that only gets the address
//   data-email                link that gets the support address
//   data-publisher            text replaced by the publisher's name
//   data-country              text replaced by the publisher's country
//   data-address, data-siret  text replaced by the publisher's address / SIRET
//   data-year                 the current year
//   data-if-X / data-if-no-X  shown only when X (store, email, publisher,
//                             country, address, siret) is set / not set
(function () {
  var c = window.KEYHOLDER || {};
  var lang = document.documentElement.lang || "en";

  function each(selector, fn) {
    Array.prototype.forEach.call(document.querySelectorAll(selector), fn);
  }
  function toggle(name, on) {
    each("[data-if-" + name + "]", function (el) { el.hidden = !on; });
    each("[data-if-no-" + name + "]", function (el) { el.hidden = on; });
  }

  // The App Store: a real button once the address is set, "Coming soon" until then.
  var store = /^https:\/\/(apps|itunes)\.apple\.com\//.test(c.appStoreUrl || "") ? c.appStoreUrl : "";
  if (store) {
    each("[data-store]", function (el) {
      el.href = store;
      el.textContent = el.getAttribute("data-store");
      el.removeAttribute("aria-disabled");
      if (el.hasAttribute("data-store-primary")) el.classList.remove("second");
    });
  }
  // Apple's badge: only its link is set, the artwork stays as Apple made it.
  if (store) each("[data-store-link]", function (el) { el.href = store; });
  toggle("store", !!store);

  var email = /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(c.supportEmail || "") ? c.supportEmail : "";
  if (email) {
    each("[data-email]", function (el) {
      el.href = "mailto:" + email;
      el.textContent = email;
    });
  }
  toggle("email", !!email);

  var name = (c.publisher || "").trim();
  if (name) each("[data-publisher]", function (el) { el.textContent = name; });
  toggle("publisher", !!name);

  // A two-letter code, named in the page's language ("FR": France).
  var code = (c.publisherCountry || "").trim().toUpperCase();
  var country = "";
  if (/^[A-Z]{2}$/.test(code)) {
    try {
      country = new Intl.DisplayNames([lang], { type: "region" }).of(code) || code;
    } catch (e) {
      country = code;
    }
  }
  if (country) each("[data-country]", function (el) { el.textContent = country; });
  toggle("country", !!country);

  var address = (c.publisherAddress || "").trim();
  if (address) each("[data-address]", function (el) { el.textContent = address; });
  toggle("address", !!address);

  var siret = (c.publisherSiret || "").trim();
  if (siret) each("[data-siret]", function (el) { el.textContent = siret; });
  toggle("siret", !!siret);

  each("[data-year]", function (el) { el.textContent = String(new Date().getFullYear()); });
})();
