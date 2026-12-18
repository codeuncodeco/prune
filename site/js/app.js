// Small Vue islands on top of a page that already works without them: the living meadow
// (with a pause button), copy buttons for code, the tab bar's current section, and sharing.
(function () {
  'use strict';
  if (!window.Vue) return;
  var createApp = Vue.createApp, h = Vue.h, ref = Vue.ref, onMounted = Vue.onMounted, onBeforeUnmount = Vue.onBeforeUnmount;

  var status = document.getElementById('status');
  function say(text) {
    if (!status) return;
    status.textContent = '';
    setTimeout(function () { status.textContent = text; }, 60);
  }

  // The meadow: the same renderer as the app, one meadow pixel per 3 CSS pixels, 12 frames a second.
  // A wrapper marked data-meadow="still" gets one frame, redrawn on resize, and no animation.
  var Meadow = {
    props: ['still'],
    setup: function (props) {
      var canvas = ref(null);
      var calm = window.matchMedia('(prefers-reduced-motion: reduce)');
      var playing = ref(!calm.matches && !props.still);
      var state = { time: 0, growth: 0.45, hover: 0, bloom: 5 };
      var hoverTarget = 0, width = 0, height = 0, context = null, timer = null, onScreen = true;
      var resizer = null, watcher = null;

      function fit() {
        var box = canvas.value.getBoundingClientRect();
        var w = Math.max(9, Math.round(box.width / 3)), hh = Math.max(9, Math.round(box.height / 3));
        if (w !== width || hh !== height) {
          width = w; height = hh;
          canvas.value.width = w; canvas.value.height = hh;
        }
      }
      function draw() { if (context) window.PruneMeadow.draw(context, width, height, state); }
      function tick() {
        state.time += 1 / 12;
        state.bloom = Math.min(11, state.bloom + 0.025);
        state.hover += (hoverTarget - state.hover) * 0.25;
        draw();
      }
      function sync() {
        var run = playing.value && onScreen && !document.hidden;
        if (run && !timer) timer = setInterval(tick, 1000 / 12);
        if (!run && timer) { clearInterval(timer); timer = null; }
      }
      function toggle() {
        playing.value = !playing.value;
        sync();
      }
      function calmChanged() {
        if (props.still) return;
        playing.value = !calm.matches;
        sync();
      }

      onMounted(function () {
        context = canvas.value.getContext('2d');
        fit();
        draw();
        if ('ResizeObserver' in window) {
          resizer = new ResizeObserver(function () { fit(); draw(); });
          resizer.observe(canvas.value);
        }
        if ('IntersectionObserver' in window) {
          watcher = new IntersectionObserver(function (entries) { onScreen = entries[0].isIntersecting; sync(); });
          watcher.observe(canvas.value);
        }
        document.addEventListener('visibilitychange', sync);
        calm.addEventListener('change', calmChanged);
        sync();
      });
      onBeforeUnmount(function () {
        clearInterval(timer);
        if (resizer) resizer.disconnect();
        if (watcher) watcher.disconnect();
        document.removeEventListener('visibilitychange', sync);
        calm.removeEventListener('change', calmChanged);
      });

      return function () {
        var art = h('canvas', {
          ref: canvas,
          'aria-hidden': 'true',
          class: 'meadow-art',
          onPointerenter: function () { hoverTarget = 0.8; },
          onPointerleave: function () { hoverTarget = 0; }
        });
        if (props.still) return art;
        return h('div', { class: 'relative h-full' }, [
          art,
          h('button', {
            type: 'button',
            class: 'absolute bottom-3 right-3 inline-flex min-h-11 min-w-11 items-center justify-center gap-2 rounded-lg border border-line bg-ground/85 px-3 text-sm font-semibold text-ink hover:bg-raised',
            onClick: toggle
          }, [
            h('svg', { 'aria-hidden': 'true', focusable: 'false', viewBox: '0 0 16 16', class: 'size-4', fill: 'currentColor' },
              playing.value
                ? [h('rect', { x: 3, y: 2.5, width: 3.5, height: 11, rx: 1 }), h('rect', { x: 9.5, y: 2.5, width: 3.5, height: 11, rx: 1 })]
                : [h('path', { d: 'M4.5 2.8v10.4a.8.8 0 0 0 1.2.7l8.3-5.2a.8.8 0 0 0 0-1.4L5.7 2.1a.8.8 0 0 0-1.2.7Z' })]),
            h('span', { class: 'sr-only sm:not-sr-only' }, playing.value ? 'Pause meadow' : 'Play meadow')
          ])
        ]);
      };
    }
  };

  if (window.PruneMeadow && window.ImageData) {
    Array.prototype.forEach.call(document.querySelectorAll('[data-meadow]'), function (spot) {
      createApp(Meadow, { still: spot.getAttribute('data-meadow') === 'still' }).mount(spot);
    });
  }

  // Tab bar: mark the tab for the section being read. Sections name their tab with data-tab.
  var tabs = document.querySelectorAll('[data-tab-link]');
  var parts = document.querySelectorAll('[data-tab]');
  if (tabs.length && parts.length) {
    var current = null, queued = false;
    var mark = function () {
      queued = false;
      var line = window.innerHeight * 0.4, found = parts[0].getAttribute('data-tab');
      Array.prototype.forEach.call(parts, function (part) {
        if (part.getBoundingClientRect().top <= line) found = part.getAttribute('data-tab');
      });
      if (window.innerHeight + window.scrollY >= document.documentElement.scrollHeight - 4) found = parts[parts.length - 1].getAttribute('data-tab');
      if (found === current) return;
      current = found;
      Array.prototype.forEach.call(tabs, function (tab) {
        if (tab.getAttribute('data-tab-link') === found) tab.setAttribute('aria-current', 'location');
        else tab.removeAttribute('aria-current');
      });
    };
    window.addEventListener('scroll', function () { if (!queued) { queued = true; requestAnimationFrame(mark); } }, { passive: true });
    window.addEventListener('resize', mark);
    mark();
  }

  // On phones, offer to send the page on to a Mac (AirDrop, Messages, Mail…), where Prune can be installed.
  var shareSpot = document.querySelector('[data-share]');
  if (shareSpot && navigator.share && window.matchMedia('(pointer: coarse)').matches) {
    createApp({
      setup: function () {
        function share() {
          navigator.share({ title: 'Prune', text: 'Prune, a free Mac app that makes images smaller', url: 'https://prune.codeuncode.com/#download' })
            .catch(function () {});
        }
        return function () {
          return h('button', { type: 'button', class: 'btn-soft', onClick: share }, 'Send to my Mac');
        };
      }
    }).mount(shareSpot);
  }

  // Demo videos: play while on screen, unless motion is reduced or the visitor paused one.
  // They carry their own controls, so they can always be paused, and work without this.
  var calm = window.matchMedia('(prefers-reduced-motion: reduce)');
  if ('IntersectionObserver' in window) {
    var watcher = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        var video = entry.target;
        if (entry.isIntersecting && !calm.matches && !video.dataset.paused) {
          video.preload = 'auto';
          video.play().catch(function () {});
        } else if (!entry.isIntersecting && !video.paused) {
          video.dataset.scrolledAway = '1';
          video.pause();
        }
      });
    }, { threshold: 0.6 });
    Array.prototype.forEach.call(document.querySelectorAll('video[data-autoplay]'), function (video) {
      video.addEventListener('pause', function () {
        if (video.dataset.scrolledAway) delete video.dataset.scrolledAway;
        else if (!video.ended) video.dataset.paused = '1';
      });
      video.addEventListener('play', function () { delete video.dataset.paused; });
      watcher.observe(video);
    });
  }

  // Copy buttons for code blocks. The code itself is plain HTML and selectable without these.
  Array.prototype.forEach.call(document.querySelectorAll('[data-copy]'), function (spot) {
    var source = document.getElementById(spot.getAttribute('data-copy'));
    var what = spot.getAttribute('data-what') || '';
    if (!source || !navigator.clipboard) return;
    createApp({
      setup: function () {
        var copied = ref(false);
        function copy() {
          navigator.clipboard.writeText(source.innerText.trim()).then(function () {
            copied.value = true;
            say('Copied to the clipboard.');
            setTimeout(function () { copied.value = false; }, 2000);
          }, function () {
            say('Couldn’t copy. Select the text and press Command-C instead.');
          });
        }
        return function () {
          return h('button', { type: 'button', class: 'btn-soft absolute right-3 top-3 min-h-11 px-4 text-sm', onClick: copy }, [
            copied.value ? 'Copied' : 'Copy',
            what ? h('span', { class: 'sr-only' }, ' ' + what) : null
          ]);
        };
      }
    }).mount(spot);
  });
})();
