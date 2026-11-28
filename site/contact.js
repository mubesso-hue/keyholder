// Fills in who publishes Keyholder and how to reach them, from config.js.
(function () {
  var c = window.KEYHOLDER || {};
  if (c.supportEmail) {
    document.querySelectorAll("[data-contact]").forEach(function (el) {
      el.textContent = "To reach us, write to ";
      var a = document.createElement("a");
      a.href = "mailto:" + c.supportEmail;
      a.textContent = c.supportEmail;
      el.appendChild(a);
      el.appendChild(document.createTextNode("."));
    });
  }
  if (c.publisher) {
    document.querySelectorAll("[data-publisher]").forEach(function (el) { el.textContent = c.publisher; });
  }
})();
