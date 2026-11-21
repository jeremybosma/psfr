/* PSFR site script. No dependencies, no tracking. */
(function () {
  "use strict";
  var doc = document;
  var reduce = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  /* Scroll reveal */
  var reveals = doc.querySelectorAll(".reveal");
  if (reduce || !("IntersectionObserver" in window)) {
    reveals.forEach(function (el) { el.classList.add("is-in"); });
  } else {
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (entry.isIntersecting) { entry.target.classList.add("is-in"); io.unobserve(entry.target); }
      });
    }, { rootMargin: "0px 0px -8% 0px", threshold: 0.08 });
    reveals.forEach(function (el) { io.observe(el); });
  }

  /* Sub-navigation menu on phones */
  var lnav = doc.querySelector(".lnav");
  var toggle = doc.querySelector(".lnav__toggle");
  if (lnav && toggle) {
    var setOpen = function (open) {
      lnav.classList.toggle("is-open", open);
      toggle.setAttribute("aria-expanded", open ? "true" : "false");
    };
    toggle.addEventListener("click", function () { setOpen(!lnav.classList.contains("is-open")); });
    lnav.querySelectorAll(".lnav__menu a").forEach(function (a) {
      a.addEventListener("click", function () { setOpen(false); });
    });
    doc.addEventListener("keydown", function (e) { if (e.key === "Escape") { setOpen(false); } });
  }

  /* Version line: read /version.json, keep the static text in the page if that fails */
  var versionTargets = doc.querySelectorAll("[data-version],[data-build],[data-size],[data-date]");
  if (versionTargets.length && window.fetch) {
    fetch("/version.json", { cache: "no-cache" })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (v) {
        if (!v) { return; }
        var date = v.date;
        var parts = /^(\d{4})-(\d{2})-(\d{2})$/.exec(v.date || "");
        if (parts) {
          var months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
          date = Number(parts[3]) + " " + months[Number(parts[2]) - 1] + " " + parts[1];
        }
        var fill = function (attr, value) {
          if (typeof value !== "string" || !value) { return; }
          doc.querySelectorAll("[" + attr + "]").forEach(function (el) { el.textContent = value; });
        };
        fill("data-version", v.version);
        fill("data-build", v.build);
        fill("data-size", v.size);
        fill("data-date", date);
      })
      .catch(function () {});
  }

  /* Film: plays muted while it is on screen, with a pause button. With reduced motion it stays a poster with native controls. */
  var film = doc.querySelector("[data-film]");
  var filmToggle = doc.querySelector("[data-film-toggle]");
  if (film && filmToggle && !reduce && "IntersectionObserver" in window) {
    var paused = false;
    var showState = function () {
      filmToggle.setAttribute("aria-pressed", paused ? "true" : "false");
      filmToggle.setAttribute("aria-label", paused ? "Play the film" : "Pause the film");
    };
    var playFilm = function () {
      var attempt = film.play();
      if (attempt && attempt.catch) { attempt.catch(function () { film.controls = true; film.parentNode.classList.remove("is-auto"); }); }
    };
    film.controls = false;
    film.muted = true;
    film.parentNode.classList.add("is-auto");
    filmToggle.addEventListener("click", function () {
      paused = !paused;
      if (paused) { film.pause(); } else { playFilm(); }
      showState();
    });
    new IntersectionObserver(function (entries) {
      if (entries[0].isIntersecting) { if (!paused) { playFilm(); } }
      else { film.pause(); }
    }, { threshold: 0.35 }).observe(film);
  }

  /* Before / after slider */
  doc.querySelectorAll(".compare").forEach(function (box) {
    var input = box.querySelector("input[type=range]");
    if (!input) { return; }
    var update = function () { box.style.setProperty("--pos", input.value + "%"); };
    input.addEventListener("input", update);
    input.addEventListener("change", update);
    update();
  });

  /* Cadence demo: two lanes drawn from the same motion.
     Off: 30 new pictures a second shown when they arrive (uneven). On: one frame in every 60 Hz slot. */
  var ARRIVALS = [0, 2, 5, 6, 8, 10, 13, 14, 16, 17];
  var CYCLE = 20;
  doc.querySelectorAll("[data-cadence]").forEach(function (root) {
    var lanes = [];
    root.querySelectorAll(".lane").forEach(function (lane) {
      var on = lane.classList.contains("lane--on");
      var ticks = lane.querySelector(".lane__ticks");
      if (ticks) {
        for (var i = 0; i < 40; i++) {
          var tick = doc.createElement("i");
          if (on) { tick.className = i % 2 ? "gen" : "real"; }
          else if (ARRIVALS.indexOf(i % CYCLE) !== -1) { tick.className = "real"; }
          ticks.appendChild(tick);
        }
      }
      lanes.push({ on: on, track: lane.querySelector(".lane__track"), dot: lane.querySelector(".lane__dot"), width: 0 });
    });
    if (reduce) { return; }

    var rate = 1;
    var clock = 0;
    var last = null;
    var visible = false;
    var raf = 0;
    var measure = function () {
      lanes.forEach(function (l) { l.width = l.track.clientWidth - l.dot.offsetWidth; });
    };
    var frame = function (now) {
      raf = 0;
      if (!visible) { last = null; return; }
      if (last !== null) { clock += Math.min(now - last, 100) / 1000 * rate; }
      last = now;
      var slot = Math.floor(clock * 60);
      lanes.forEach(function (l) {
        var source;
        if (l.on) { source = slot / 60; }
        else {
          var s = slot % CYCLE;
          var k = 0;
          for (var i = 0; i < ARRIVALS.length; i++) { if (ARRIVALS[i] <= s) { k = i; } }
          source = (Math.floor(slot / CYCLE) * CYCLE + k * 2) / 60;
        }
        var p = (source * 0.42) % 1;
        l.dot.style.transform = "translate3d(" + (p * l.width).toFixed(1) + "px,0,0)";
      });
      raf = requestAnimationFrame(frame);
    };
    var start = function () { if (!raf) { raf = requestAnimationFrame(frame); } };
    measure();
    window.addEventListener("resize", measure);
    if ("IntersectionObserver" in window) {
      new IntersectionObserver(function (entries) {
        visible = entries[0].isIntersecting;
        if (visible) { measure(); start(); }
      }).observe(root);
    } else { visible = true; start(); }

    root.querySelectorAll("[data-rate]").forEach(function (btn) {
      btn.addEventListener("click", function () {
        rate = Number(btn.getAttribute("data-rate")) || 1;
        root.querySelectorAll("[data-rate]").forEach(function (b) { b.setAttribute("aria-pressed", b === btn ? "true" : "false"); });
      });
    });
  });
})();
