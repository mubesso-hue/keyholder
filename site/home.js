// The home page's movement, apart from the pixel scenes (scene.js):
// the header, the phone menu, sections fading in, the typed slogan, the hero
// phone's screens, the "How it works" story, the given-time ring, the parallax
// and the "Pause animations" button. With reduced motion, or once paused,
// everything holds still and every text is shown whole.
(function () {
  "use strict";
  var root = document.documentElement;
  var reduce = window.matchMedia("(prefers-reduced-motion: reduce)");
  var KEY = "keyholder-still";
  var paused = false;
  try { paused = localStorage.getItem(KEY) === "1"; } catch (e) { /* private mode */ }
  function still() { return paused || reduce.matches; }
  function each(sel, fn) { Array.prototype.forEach.call(document.querySelectorAll(sel), fn); }
  root.classList.add("js");

  // ---- header: a backdrop once the page has scrolled; the phone menu -------
  var bar = document.querySelector(".bar");
  function onScrollBar() { if (bar) bar.classList.toggle("scrolled", window.scrollY > 8); }
  var burger = document.querySelector(".burger"), menu = document.getElementById("menu");
  if (burger && menu) {
    burger.addEventListener("click", function () {
      var open = burger.getAttribute("aria-expanded") !== "true";
      burger.setAttribute("aria-expanded", String(open));
      root.classList.toggle("menu-open", open);
    });
    menu.addEventListener("click", function (e) {
      if (e.target.closest("a")) { burger.setAttribute("aria-expanded", "false"); root.classList.remove("menu-open"); }
    });
    document.addEventListener("keydown", function (e) {
      if (e.key === "Escape" && root.classList.contains("menu-open")) {
        burger.setAttribute("aria-expanded", "false"); root.classList.remove("menu-open"); burger.focus();
      }
    });
  }

  // ---- sections fade up as they come into view ------------------------------
  if ("IntersectionObserver" in window) {
    var seen = new IntersectionObserver(function (entries) {
      entries.forEach(function (en) { if (en.isIntersecting) { en.target.classList.add("in"); seen.unobserve(en.target); } });
    }, { rootMargin: "0px 0px -8% 0px" });
    each(".reveal", function (el) { seen.observe(el); });
  } else each(".reveal", function (el) { el.classList.add("in"); });

  // ---- the slogan types itself, once ---------------------------------------
  var slogan = document.querySelector("[data-type]");
  if (slogan && !still()) {
    var text = slogan.textContent;
    slogan.parentNode.setAttribute("aria-label", text);
    slogan.setAttribute("aria-hidden", "true");
    slogan.textContent = "";
    var i = 0;
    setTimeout(function type() {
      if (still()) { slogan.textContent = text; return; }
      slogan.textContent = text.slice(0, ++i);
      if (i < text.length) setTimeout(type, 42 + Math.random() * 40);
    }, 700);
  }

  // ---- the hero phone: three screens, each with its card --------------------
  var stage = document.querySelector(".hero .stage");
  var heroIndex = 0, heroTimer = null;
  function showHero(n) {
    if (!stage) return;
    heroIndex = n;
    stage.setAttribute("data-screen", String(n));
  }
  function runHero() {
    clearInterval(heroTimer);
    if (!stage || still()) return;
    heroTimer = setInterval(function () {
      if (!document.hidden) showHero((heroIndex + 1) % 3);
    }, 4500);
  }

  // ---- "How it works": the step in the middle of the screen is the one shown -
  var steps = Array.prototype.slice.call(document.querySelectorAll(".step"));
  var storyStage = document.querySelector(".story-stage");
  var list = document.querySelector(".steps");
  var keymark = document.querySelector(".keymark"), fill = document.querySelector(".steps .fill");
  function showStep(n) {
    steps.forEach(function (li, i) {
      li.classList.toggle("on", i === n);
      li.classList.toggle("done", i < n);
    });
    if (storyStage) storyStage.setAttribute("data-step", String(n + 1));
    if (keymark && steps[n]) {
      var y = steps[n].offsetTop;
      keymark.style.transform = "translateY(" + y + "px)";
      if (fill) fill.style.height = y + "px";
    }
  }
  if (steps.length && "IntersectionObserver" in window) {
    var middle = new IntersectionObserver(function (entries) {
      entries.forEach(function (en) { if (en.isIntersecting) showStep(steps.indexOf(en.target)); });
    }, { rootMargin: "-48% 0px -48% 0px" });
    steps.forEach(function (li) { middle.observe(li); });
    showStep(0);
    window.addEventListener("resize", function () {
      var on = steps.findIndex(function (li) { return li.classList.contains("on"); });
      showStep(Math.max(0, on));
    });
  }

  // ---- given time counts down while the card is on screen ---------------------
  var clock = document.querySelector("[data-countdown]"), ring = document.querySelector(".ring");
  var left = 18 * 60 + 24, clockTimer = null;
  function tick() {
    if (!clock || still() || document.hidden) return;
    left = left > 15 * 60 ? left - 1 : 18 * 60 + 24;
    var m = Math.floor(left / 60), s = left % 60;
    clock.textContent = m + ":" + (s < 10 ? "0" : "") + s;
    if (ring) ring.style.setProperty("--left", (left / 1800 * 100).toFixed(2) + "%");
  }
  if (clock && "IntersectionObserver" in window) {
    new IntersectionObserver(function (entries) {
      clearInterval(clockTimer);
      if (entries[0].isIntersecting && !still()) clockTimer = setInterval(tick, 1000);
    }).observe(clock);
  }

  // ---- parallax: the sky slower than the page, the phone a little faster ------
  var hero = document.querySelector(".hero"), frame = 0;
  function parallax() {
    frame = 0;
    if (!hero) return;
    var y = still() ? 0 : Math.min(window.scrollY, hero.offsetHeight);
    hero.style.setProperty("--sy", y.toFixed(1));
  }
  window.addEventListener("scroll", function () {
    onScrollBar();
    if (!frame) frame = requestAnimationFrame(parallax);
  }, { passive: true });
  onScrollBar();

  // ---- the "Pause animations" button ----------------------------------------
  var toggle = document.querySelector("[data-motion]");
  function apply() {
    root.classList.toggle("still", still());
    if (toggle) {
      toggle.setAttribute("aria-pressed", String(paused));
      var label = toggle.getAttribute(paused ? "data-play" : "data-pause");
      toggle.setAttribute("aria-label", label);
      toggle.title = label;
    }
    if (window.KeyholderScene) window.KeyholderScene.pause(paused);
    if (still() && slogan) slogan.textContent = slogan.parentNode.getAttribute("aria-label") || slogan.textContent;
    runHero();
    parallax();
  }
  if (toggle) {
    toggle.hidden = false;
    toggle.addEventListener("click", function () {
      paused = !paused;
      try { localStorage.setItem(KEY, paused ? "1" : "0"); } catch (e) { /* private mode */ }
      apply();
    });
  }
  if (reduce.addEventListener) reduce.addEventListener("change", apply);
  showHero(0);
  apply();
})();
