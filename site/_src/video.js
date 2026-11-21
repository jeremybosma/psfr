/* Draws the PSFR film at time t (seconds). Everything is a pure function of t, so frames can be captured one by one. */
(function () {
  "use strict";
  var FADE = 0.35, RISE = 0.6;
  var clamp = function (x) { return Math.max(0, Math.min(1, x)); };
  var ease = function (x) { x = clamp(x); return 1 - Math.pow(1 - x, 3); };
  var scenes = [].slice.call(document.querySelectorAll(".scene"));
  var ticks = document.querySelector("[data-ticks]");
  for (var i = 0; i < 32; i++) { var el = document.createElement("i"); if (i % 2) { el.className = "gen"; } ticks.appendChild(el); }

  window.renderAt = function (t) {
    scenes.forEach(function (scene) {
      var a = Number(scene.getAttribute("data-in")), b = Number(scene.getAttribute("data-out"));
      var lt = t - a;
      scene.style.opacity = (clamp(lt / FADE) * clamp((b - t) / FADE)).toFixed(3);
      scene.querySelectorAll("[data-at]").forEach(function (node) {
        var p = ease((lt - Number(node.getAttribute("data-at"))) / RISE);
        node.style.opacity = p.toFixed(3);
        node.style.transform = "translate3d(0," + ((1 - p) * 26).toFixed(2) + "px,0)";
      });
      var zoom = scene.querySelector("[data-zoom]");
      if (zoom) {
        var z = ease((lt - 0.3) / RISE);
        zoom.style.opacity = z.toFixed(3);
        zoom.style.transform = "translate3d(0," + ((1 - z) * 26).toFixed(2) + "px,0) scale(" + (1 + 0.035 * clamp(lt / (b - a))).toFixed(4) + ")";
      }
      if (scene.contains(ticks)) {
        ticks.childNodes.forEach(function (tick, n) {
          var at = n % 2 ? 1.25 + n * 0.022 : 0.3 + n * 0.008;
          var p = ease((lt - at) / 0.3);
          tick.style.opacity = p.toFixed(3);
          tick.style.transform = "scaleY(" + (0.3 + 0.7 * p).toFixed(3) + ")";
        });
      }
    });
  };
  var m = /[?&]t=([0-9.]+)/.exec(location.search);
  if (m) { window.renderAt(Number(m[1])); return; }
  var start = performance.now();
  (function loop(now) { window.renderAt(((now - start) / 1000) % 13); requestAnimationFrame(loop); })(start);
})();
