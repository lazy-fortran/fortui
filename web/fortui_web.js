// Browser host for the fortui web backend (fortui_web.f90), linked with
// emcc --js-library. Containers become flex boxes and controls native
// elements; the browser lays them out. Elements report what happens to them
// (activated, focused, edited, submitted) as semantic events, and the host
// calls the Fortran frame step only when something happened.
//
// Every element carries a stable data-key, so a page rendered by the server
// is adopted rather than rebuilt (no flash when the WebAssembly starts).
addToLibrary({
  $FUI__deps: ['$UTF8ToString', '$FS'],
  $FUI: {
    root: null,
    els: new Map(),
    events: [],
    scheduled: false,
    started: false,
    fileSequence: 0,
    filePicker: null,
    // Characters typed after a taken press, until the next frame (type-ahead).
    ahead: null,
    HOST: { activate: 1, focus: 2, blur: 3, value: 4, submit: 5 },
    // Named keys as the runtime numbers them (KEY_* in fortui_input).
    KEYS: { Enter: 1, Escape: 2, Tab: 3, Backspace: 4, Delete: 5, Home: 6, End: 7, ArrowLeft: 8,
      ArrowRight: 9, ArrowUp: 10, ArrowDown: 11, PageUp: 12, PageDown: 13, ' ': 14, Insert: 15 },
    // A key press as [named key, flags, code point], or null for keys that are
    // none of the application's (modifiers alone, function keys). Flags: Ctrl
    // 1, Alt 2, Shift 4, Meta 8, 16 where Cmd is the command modifier, 32 a
    // repeat, and 256 times what the element with the focus does with keys
    // itself: 1 Enter and Space (a button), 2 also the navigation keys (a
    // slider), 3 typing (a field of one line), 4 everything (several lines, a
    // select, editable content).
    key: function (e) {
      var named = FUI.KEYS[e.key] || 0, code = 0;
      if (!named) {
        if (typeof e.key !== 'string' || Array.from(e.key).length !== 1) return null;
        code = e.key.codePointAt(0);
      }
      // AltGr types a character; it is not Ctrl with Alt.
      var typing = e.getModifierState && e.getModifierState('AltGraph');
      var flags = (e.ctrlKey && !typing ? 1 : 0) | (e.altKey && !typing ? 2 : 0) |
        (e.shiftKey ? 4 : 0) | (e.metaKey ? 8 : 0) | (e.repeat ? 32 : 0);
      // With a modifier, a key whose layout gives no ASCII character (Cyrillic,
      // Alt on macOS) is the letter or digit printed on it.
      var at = (flags & 11) && code > 127 && /^(Key[A-Z]|Digit[0-9])$/.test(e.code || '');
      if (at) code = e.code.slice(-1).toLowerCase().charCodeAt(0);
      if (/Mac|iPhone|iPad/.test(navigator.platform)) flags |= 16;
      var t = e.target, tag = t && t.tagName, uses = 0;
      if (tag === 'TEXTAREA' || tag === 'SELECT' || (t && t.isContentEditable)) uses = 4;
      else if (tag === 'INPUT') {
        if (/^(text|search|url|tel|email|password)$/.test(t.type)) uses = 3;
        else if (/^(checkbox|button|submit|reset|image|file)$/.test(t.type)) uses = 1;
        else uses = t.type === 'range' || t.type === 'radio' ? 2 : 4;
      } else if (tag === 'BUTTON' || tag === 'SUMMARY' || (tag === 'A' && t.hasAttribute('href'))) uses = 1;
      return [named, flags | (uses << 8), code];
    },
    // Frame scheduling: one animation frame per burst of events.
    request: function () {
      if (FUI.scheduled || !FUI.started) return;
      FUI.scheduled = true;
      // A hidden page gets no animation frames; its state still advances
      // (messages, theme), so it composes on a timer instead.
      if (document.hidden) setTimeout(FUI.step, 0); else requestAnimationFrame(FUI.step);
    },
    step: function () {
      FUI.scheduled = false;
      if (Module._fortui_web_step()) FUI.request();
    },
    push: function (ev) { FUI.events.push(ev); FUI.request(); },
    // On phones and tablets the system keyboard opens only for an editable
    // element focused during a tap. A canvas that takes the keyboard
    // therefore has a hidden text field, focused when the canvas is tapped:
    // what is typed there arrives as key presses, as from a hardware
    // keyboard. One space stays in the field, so Backspace on an empty
    // field still reports.
    proxy: null,
    proxyOwner: null,
    makeProxy: function () {
      var t = document.createElement('textarea');
      t.className = 'fui-keys';
      t.setAttribute('aria-hidden', 'true');
      t.setAttribute('autocapitalize', 'off');
      t.setAttribute('autocomplete', 'off');
      t.setAttribute('autocorrect', 'off');
      t.setAttribute('enterkeyhint', 'enter');
      t.spellcheck = false;
      t.tabIndex = -1;
      var reset = function () { t.value = ' '; t.setSelectionRange(1, 1); };
      reset();
      var text = function (s) {
        Array.from(s || '').forEach(function (ch) {
          if (ch === '\n') { FUI.press(1, 0, 0); return; }
          if (ch === ' ') { FUI.press(14, 0, 0); return; }
          var code = ch.codePointAt(0);
          if (code >= 32) FUI.press(0, 0, code);
        });
      };
      t.addEventListener('beforeinput', function (e) {
        var type = e.inputType || '';
        if (type === 'insertCompositionText') return;
        e.preventDefault();
        if (type === 'insertText' || type === 'insertReplacementText') text(e.data);
        else if (type === 'insertFromPaste' || type === 'insertFromDrop')
          text(e.data || (e.dataTransfer && e.dataTransfer.getData('text/plain')));
        else if (type === 'insertLineBreak' || type === 'insertParagraph') FUI.press(1, 0, 0);
        else if (type === 'deleteContentBackward') FUI.press(4, 0, 0);
        else if (type === 'deleteWordBackward') FUI.press(4, FUI.wordFlag(), 0);
        else if (type === 'deleteContentForward') FUI.press(5, 0, 0);
        reset();
      });
      t.addEventListener('compositionend', function (e) { text(e.data); reset(); });
      t.addEventListener('input', function () { if (t.value !== ' ') reset(); });
      document.body.appendChild(t);
      FUI.proxy = t;
    },
    // Alt (Option) deletes words on Apple systems, Ctrl elsewhere.
    wordFlag: function () { return /Mac|iPhone|iPad/.test(navigator.platform) ? 2 : 1; },
    press: function (named, flags, code) {
      if (/Mac|iPhone|iPad/.test(navigator.platform)) flags |= 16;
      var claim = Module._fortui_web_key(named, flags, code);
      if (claim & 1) FUI.push([2, named, flags, code]);
    },
    // For other libraries delivering asynchronous results (fetch): compose a
    // frame so the application can look at them.
    wakeUp: function () { FUI.request(); },
    host: function (kind, el, value) {
      var id = el && el.dataset.id;
      if (!id) return;
      FUI.push([5, kind, id + (value === undefined ? '' : '\x1f' + value)]);
    },
    isReporting: function (el) {
      var start = el.dataset.id + '\x1f';
      return FUI.events.some(function (e) { return e[0] === 5 && e[1] === FUI.HOST.value && e[2].startsWith(start); });
    },
    resize: function () {
      var vv = window.visualViewport, h = vv ? vv.height : window.innerHeight;
      // The keyboard covers the bottom of the page: the root shrinks to what
      // remains visible, and the page stays where it is.
      if (vv && FUI.root === document.body) {
        document.documentElement.style.setProperty('--fui-visible-height', h + 'px');
        if (vv.offsetTop) window.scrollTo(0, 0);
      }
      var cs = getComputedStyle(FUI.root), pad = (parseFloat(cs.paddingTop) || 0) + (parseFloat(cs.paddingBottom) || 0);
      var side = (parseFloat(cs.paddingLeft) || 0) + (parseFloat(cs.paddingRight) || 0);
      if (FUI.root !== document.body || !document.body.classList.contains('fui-app')) pad = side = 0;
      FUI.push([4, FUI.root.clientWidth - side, Math.round(h - pad), window.devicePixelRatio || 1]);
    },
    install: function () {
      var root = FUI.root, H = FUI.HOST;
      root.addEventListener('click', function (e) {
        var el = e.target.closest('[data-id]');
        if (!el || !root.contains(el)) return;
        // A link inside a text (text with `picked`) reports the number of its run.
        if (e.target.dataset.run) { e.preventDefault(); FUI.host(H.value, el, e.target.dataset.run); return; }
        if (el.tagName === 'BUTTON') {
          if (el.hasAttribute('data-file-accept')) FUI.chooseFile(el);
          else FUI.host(H.activate, el);
        }
        // A plain click on a link is the application's to handle; with a
        // modifier or another button the browser opens the location itself.
        if (el.tagName === 'A' && e.button === 0 && !e.metaKey && !e.ctrlKey &&
          !e.shiftKey && !e.altKey) {
          e.preventDefault();
          FUI.host(H.activate, el);
        }
      });
      root.addEventListener('change', function (e) {
        var el = e.target.closest('[data-id]');
        if (el && e.target.type === 'checkbox') FUI.host(H.activate, el);
        if (el && el.tagName === 'SELECT') FUI.host(H.value, el, el.value);
      });
      root.addEventListener('input', function (e) {
        var t = e.target, el = t.closest('[data-id]');
        if (!el || (t.tagName !== 'INPUT' && t.tagName !== 'TEXTAREA')) return;
        if (t.type === 'checkbox' || t.type === 'file') return;
        t._reported = t.value;
        FUI.host(H.value, el, t.value);
      });
      // The hidden keyboard field stands for the canvas it was focused for.
      root.addEventListener('focusin', function (e) {
        if (e.target === FUI.proxy) { FUI.host(H.focus, FUI.proxyOwner); return; }
        FUI.host(H.focus, e.target.closest('[data-id]'));
      });
      root.addEventListener('focusout', function (e) {
        if (e.target === FUI.proxy) { FUI.host(H.blur, FUI.proxyOwner); return; }
        if (e.relatedTarget === FUI.proxy && e.target === FUI.proxyOwner) return;
        FUI.host(H.blur, e.target.closest('[data-id]'));
      });
      // One path for keys. The runtime says whether the application wants a
      // press and whether the browser's own action must not happen: that is so
      // for the chords the last frame asked for (ui_shortcut), never for a key
      // the element with the focus uses itself; Escape always arrives.
      window.addEventListener('keydown', function (e) {
        // Keys of a composition belong to the input method.
        if (e.isComposing || e.keyCode === 229) return;
        var t = e.target;
        if (e.key === 'Enter' && t.tagName === 'INPUT' && t.type === 'text' && root.contains(t)) {
          FUI.host(H.submit, t.closest('[data-id]'));
        }
        if (e.key === 'Enter' && t.tagName === 'SELECT' && root.contains(t)) {
          e.preventDefault(); FUI.host(H.submit, t); return;
        }
        var k = FUI.key(e);
        if (!k) return;
        if (t === FUI.proxy) {
          // Typed characters come through the field's input events; named
          // keys and chords are the canvas's, not the hidden field's.
          if (!k[0] && !e.ctrlKey && !e.metaKey && !e.altKey) return;
          k[1] &= 255;
          var c = Module._fortui_web_key(k[0], k[1], k[2]);
          e.preventDefault();
          if (c & 1) FUI.push([2, k[0], k[1], k[2]]);
          return;
        }
        // Type-ahead: after a press the application took, characters typed
        // outside fields before its next frame are remembered (and handled as
        // usual). If that frame moves the focus into a text field, they are
        // typed there, so typing right after a shortcut loses nothing.
        var field = t && (t.tagName === 'TEXTAREA' || (t.tagName === 'INPUT' && /^(text|search|url|tel|email|password)$/.test(t.type)));
        if (FUI.ahead && !field && e.key.length === 1 && !e.ctrlKey && !e.metaKey && !e.altKey) FUI.ahead.push(e.key);
        var claim = Module._fortui_web_key(k[0], k[1], k[2]);
        if (claim & 2) e.preventDefault();
        if (claim & 1) {
          FUI.push([2, k[0], k[1], k[2]]);
          if (!field && !FUI.ahead) FUI.ahead = [];
        }
      });
      // Canvases are drawn by the application: they get pointer coordinates
      // in the runtime's own layout units.
      // Mouse, pen and fingers with pressure, tilt and identity; a move brings
      // all its coalesced samples, so ink sees every position.
      ['pointerdown', 'pointermove', 'pointerup', 'pointercancel'].forEach(function (type) {
        root.addEventListener(type, function (e) {
          var c = e.target.closest('canvas[data-id]');
          if (!c) return;
          if (type === 'pointerdown' && c.setPointerCapture) c.setPointerCapture(e.pointerId);
          if (type === 'pointerdown' && c._keys && e.pointerType === 'mouse') {
            c.tabIndex = -1;
            c.focus({ preventScroll: true });
          }
          if (type === 'pointerup' && c._keys && e.pointerType !== 'mouse') {
            if (!FUI.proxy) FUI.makeProxy();
            FUI.proxyOwner = c;
            FUI.proxy.focus({ preventScroll: true });
          }
          var r = c.getBoundingClientRect(), up = type === 'pointerup' || type === 'pointercancel';
          var kind = e.pointerType === 'pen' ? 1 : e.pointerType === 'touch' ? 2 : 0;
          var list = type === 'pointermove' && e.getCoalescedEvents ? e.getCoalescedEvents() : [];
          if (!list.length) list = [e];
          list.forEach(function (p) {
            var down = up ? 0 : (kind === 2 ? 1 : (p.buttons & 1));
            var pressure = kind === 0 ? (down ? 0.5 : 0) : (p.pressure || 0);
            FUI.push([1, c._x + p.clientX - r.left, c._y + p.clientY - r.top, down, kind, pressure,
              p.tiltX || 0, p.tiltY || 0, e.pointerId]);
          });
        });
      });
      // A tap ends with mouse events and a click on the canvas, which moves
      // the focus away from the keyboard field and closes the system
      // keyboard (iOS). On a keyboard canvas they are not needed: the pointer
      // events above carry the tap, and the field keeps the focus, which is
      // only given in answer to a tap.
      root.addEventListener('touchend', function (e) {
        var c = e.target.closest && e.target.closest('canvas[data-id]');
        if (!c || !c._keys) return;
        e.preventDefault();
        if (FUI.proxy && document.activeElement !== FUI.proxy) {
          FUI.proxyOwner = c;
          FUI.proxy.focus({ preventScroll: true });
        }
      }, { passive: false });
      root.addEventListener('mousedown', function (e) {
        var c = e.target.closest && e.target.closest('canvas[data-id]');
        if (c && c._keys && FUI.proxy && document.activeElement === FUI.proxy) e.preventDefault();
      });
      root.addEventListener('wheel', function (e) {
        if (!e.target.closest('canvas[data-id]')) return;
        e.preventDefault();
        var steps = e.deltaY / (e.deltaMode === 1 ? 3 : 100);
        FUI.push([3, Math.round(-steps), -steps, 0]);
      }, { passive: false });
      // Scroll containers: whether the view is at the end, and the offset
      // for those that compose only what is in view.
      root.addEventListener('scroll', function (e) {
        var el = e.target;
        if (!el.classList || !el.classList.contains('fui-scroll')) return;
        el._atEnd = el.scrollTop + el.clientHeight >= el.scrollHeight - 2;
        if (el._reports && el.dataset.box) FUI.push([5, H.value, el.dataset.box + '\x1f' + Math.round(el.scrollTop)]);
      }, true);
      // A press outside an open popup (and outside what opened it) closes it.
      document.addEventListener('pointerdown', function (e) {
        FUI.popups.forEach(function (p) {
          var owner = p.parentElement;
          if (p.contains(e.target) || (owner && owner !== root && owner.contains(e.target))) return;
          if (p.dataset.box) FUI.push([5, 6, p.dataset.box]);
        });
      }, true);
      root.addEventListener('dblclick', function (e) {
        var el = e.target.closest('select[data-id]');
        if (el) FUI.host(H.submit, el);
      });
      window.addEventListener('resize', FUI.resize);
      if (window.visualViewport) {
        window.visualViewport.addEventListener('resize', FUI.resize);
        window.visualViewport.addEventListener('scroll', FUI.resize);
      }
      // Back and Forward change the address: a frame reads it again.
      window.addEventListener('popstate', function () { FUI.request(); });
      // The system's light or dark preference: a following theme switches at once.
      window.matchMedia('(prefers-color-scheme: dark)').addEventListener('change', function () { FUI.push([6]); });
    },
    tags: { 2: 'button', 3: 'input', 4: 'label', 5: 'button', 6: 'canvas', 8: 'input', 9: 'a',
      10: 'textarea', 11: 'select', 12: 'span', 13: 'span', 14: 'select', 15: 'button', 18: 'progress' },
    // A symbol: SVG path data from fortui_icons in a 24 x 24 box, stroked in
    // the text colour.
    svg: function (d, size) {
      var ns = 'http://www.w3.org/2000/svg', svg = document.createElementNS(ns, 'svg');
      svg.setAttribute('viewBox', '0 0 24 24');
      svg.setAttribute('aria-hidden', 'true');
      svg.setAttribute('class', 'fui-icon');
      if (size) { svg.setAttribute('width', size); svg.setAttribute('height', size); }
      var path = document.createElementNS(ns, 'path');
      path.setAttribute('d', d);
      svg.appendChild(path);
      return svg;
    },
    // Symbol and label as an element's content, rebuilt only when they change.
    labelled: function (el, d, text) {
      if (el._d === d && el._label === text) return;
      el._d = d; el._label = text;
      if (!d) { el.textContent = text; return; }
      var parts = [FUI.svg(d)];
      if (text) { var span = document.createElement('span'); span.textContent = text; parts.push(span); }
      el.replaceChildren.apply(el, parts);
    },
    // Popups open in this frame: a press outside one dismisses it.
    popups: [],
    // Meshes: one WebGL2 context for all canvases; buffers per store slot,
    // uploaded again only when the geometry version changes.
    gl: null, meshes: new Map(),
    mesh: function (l, w, h) {
      if (FUI.gl === false) return null;
      if (!FUI.gl) {
        var c = document.createElement('canvas');
        var g = c.getContext('webgl2', { antialias: true, premultipliedAlpha: false, preserveDrawingBuffer: true });
        if (!g) { FUI.gl = false; return null; }
        // Shading as fortui_mesh does it: the vertex normal where there is
        // one, else the face's, lit from either side.
        var vs = '#version 300 es\nin vec3 p; in vec4 c; in vec3 nv; uniform mat4 m; out vec3 wp; out vec4 vc; out vec3 vn;' +
          'void main() { wp = p; vc = c; vn = nv; gl_Position = m * vec4(p, 1.0); }';
        var fs = '#version 300 es\nprecision highp float; in vec3 wp; in vec4 vc; in vec3 vn; uniform vec3 light; out vec4 o;' +
          'void main() { vec3 n = length(vn) > 0.0 ? vn : cross(dFdx(wp), dFdy(wp)); float f = 0.3;' +
          ' if (length(n) > 0.0) f = 0.3 + 0.7 * abs(dot(normalize(n), normalize(light)));' +
          ' o = vec4(vc.rgb * f, vc.a); }';
        var prog = g.createProgram();
        [[g.VERTEX_SHADER, vs], [g.FRAGMENT_SHADER, fs]].forEach(function (k) {
          var sh = g.createShader(k[0]); g.shaderSource(sh, k[1]); g.compileShader(sh); g.attachShader(prog, sh);
        });
        g.linkProgram(prog);
        FUI.gl = { canvas: c, g: g, prog: prog, m: g.getUniformLocation(prog, 'm'),
          light: g.getUniformLocation(prog, 'light'), p: g.getAttribLocation(prog, 'p'), c: g.getAttribLocation(prog, 'c'),
          nv: g.getAttribLocation(prog, 'nv') };
      }
      var G = FUI.gl, g = G.g, slot = +l[3], n = +l[5], k = +l[6];
      if (G.canvas.width !== w || G.canvas.height !== h) { G.canvas.width = w; G.canvas.height = h; }
      var mesh = FUI.meshes.get(slot);
      if (!mesh) { mesh = { vao: g.createVertexArray(), p: g.createBuffer(), c: g.createBuffer(), n: g.createBuffer(), i: g.createBuffer() }; FUI.meshes.set(slot, mesh); }
      if (mesh.version !== l[4]) {
        var xyz = FUI.array(Float32Array, slot, 5, 3 * n), rgba = FUI.array(Uint8Array, slot, 2, 4 * n);
        var idx = FUI.array(Uint32Array, slot, 4, k), nrm = FUI.array(Float32Array, slot, 6, 3 * n);
        if (!xyz || !rgba || !idx || !nrm) return null;
        g.bindVertexArray(mesh.vao);
        g.bindBuffer(g.ARRAY_BUFFER, mesh.p); g.bufferData(g.ARRAY_BUFFER, xyz, g.STATIC_DRAW);
        g.enableVertexAttribArray(G.p); g.vertexAttribPointer(G.p, 3, g.FLOAT, false, 0, 0);
        g.bindBuffer(g.ARRAY_BUFFER, mesh.c); g.bufferData(g.ARRAY_BUFFER, rgba, g.STATIC_DRAW);
        g.enableVertexAttribArray(G.c); g.vertexAttribPointer(G.c, 4, g.UNSIGNED_BYTE, true, 0, 0);
        g.bindBuffer(g.ARRAY_BUFFER, mesh.n); g.bufferData(g.ARRAY_BUFFER, nrm, g.STATIC_DRAW);
        g.enableVertexAttribArray(G.nv); g.vertexAttribPointer(G.nv, 3, g.FLOAT, false, 0, 0);
        g.bindBuffer(g.ELEMENT_ARRAY_BUFFER, mesh.i); g.bufferData(g.ELEMENT_ARRAY_BUFFER, idx, g.STATIC_DRAW);
        g.bindVertexArray(null);
        mesh.version = l[4]; mesh.count = k;
      }
      g.viewport(0, 0, w, h);
      g.clearColor(0, 0, 0, 0); g.clearDepth(1); g.clear(g.COLOR_BUFFER_BIT | g.DEPTH_BUFFER_BIT);
      g.enable(g.DEPTH_TEST); g.depthFunc(g.LESS);
      g.useProgram(G.prog);
      g.uniformMatrix4fv(G.m, false, l.slice(10, 26).map(Number));
      g.uniform3f(G.light, +l[7], +l[8], +l[9]);
      g.bindVertexArray(mesh.vao);
      g.drawElements(g.TRIANGLES, mesh.count, g.UNSIGNED_INT, 0);
      g.bindVertexArray(null);
      return G;
    },
    // Canvas layers drawn with Canvas 2D: images are cached per store slot
    // and data version, lines and points are read from the Fortran arrays.
    colour: function (c) {
      return 'rgba(' + (c & 255) + ',' + ((c >>> 8) & 255) + ',' + ((c >>> 16) & 255) + ',' + (((c >>> 24) & 255) / 255) + ')';
    },
    // An image layer's pixels as a canvas, kept per slot and version.
    image: function (el, slot, version, iw, ih, used) {
      var cached = el._images.get(slot);
      used.add(slot);
      if (!cached || cached.version !== version || cached.w !== iw || cached.h !== ih) {
        var px8 = FUI.array(Uint8ClampedArray, slot, 2, iw * ih * 4);
        if (!px8) return null;
        var c = cached && cached.canvas && cached.w === iw && cached.h === ih ? cached.canvas : document.createElement('canvas');
        c.width = iw; c.height = ih;
        c.getContext('2d').putImageData(new ImageData(new Uint8ClampedArray(px8), iw, ih), 0, 0);
        cached = { version: version, w: iw, h: ih, canvas: c };
        el._images.set(slot, cached);
      }
      return cached;
    },
    array: function (Type, slot, which, n) {
      if (typeof _fortui_web_layer_ptr !== 'function' || n <= 0) return null;
      var p = _fortui_web_layer_ptr(slot, which);
      return p ? new Type(HEAPU8.buffer, p, n) : null;
    },
    // Character cells: backgrounds in runs, then each glyph in its cell with
    // the monospace face shrunk until its advance fits the cell, then
    // underline, strike-through and the cursor (CELL_* in fortui_frame).
    mono: 'ui-monospace, "SF Mono", Menlo, "DejaVu Sans Mono", Consolas, monospace',
    cells: function (ctx, l, slot, canvasWidth) {
      var cols = +l[5], rows = +l[6], x0 = +l[7], y0 = +l[8], w = +l[9], h = +l[10];
      var size = +l[11] || 14, extend = l[12] === '1', n = cols * rows;
      var cp = FUI.array(Int32Array, slot, 7, n), fg = FUI.array(Uint32Array, slot, 8, n);
      var bg = FUI.array(Uint32Array, slot, 9, n), at = FUI.array(Int32Array, slot, 10, n);
      if (!cp || !fg || !bg || !at || !cols || !rows) return;
      var cw = w / cols, ch = h / rows, r, c, k;
      ctx.font = size + 'px ' + FUI.mono;
      var adv = ctx.measureText('M').width || cw, px = adv > cw ? size * cw / adv : size;
      var faces = {};
      var face = function (a) {
        var key = a & 3;
        if (!faces[key]) faces[key] = (a & 2 ? 'italic ' : '') + (a & 1 ? 'bold ' : '') + px + 'px ' + FUI.mono;
        return faces[key];
      };
      for (r = 0; r < rows; r++) {
        var y = y0 + r * ch;
        for (c = 0; c < cols;) {
          k = r * cols + c;
          var b = bg[k], e = c + 1;
          while (e < cols && bg[r * cols + e] === b) e++;
          if (b) {
            var right = extend && e === cols ? Math.max(x0 + e * cw, canvasWidth) : x0 + e * cw;
            ctx.fillStyle = FUI.colour(b); ctx.fillRect(x0 + c * cw, y, right - (x0 + c * cw), ch);
          }
          c = e;
        }
      }
      ctx.textBaseline = 'middle'; ctx.textAlign = 'left';
      var font = '';
      for (r = 0; r < rows; r++) {
        var ym = y0 + (r + 0.5) * ch, yt = y0 + r * ch;
        for (c = 0; c < cols; c++) {
          k = r * cols + c;
          var a = at[k];
          if (a & 32) continue;
          var x = x0 + c * cw, cellw = (a & 16) ? 2 * cw : cw, col = FUI.colour(fg[k]);
          if ((a & 128) && !(a & 256) && !(a & 4)) {
            // A block cursor: the cell inverted.
            ctx.fillStyle = col; ctx.fillRect(x, yt, cellw, ch);
            col = FUI.colour(bg[k] || 0xff000000 | 0);
          }
          var code = cp[k];
          if (code > 32) {
            var f = face(a);
            if (f !== font) { ctx.font = f; font = f; }
            ctx.globalAlpha = (a & 64) ? 0.6 : 1;
            ctx.fillStyle = col;
            ctx.fillText(String.fromCodePoint(code), x, ym);
            ctx.globalAlpha = 1;
          }
          if (a & 4) { ctx.fillStyle = col; ctx.fillRect(x, yt + ch - Math.max(1, ch / 14), cellw, Math.max(1, ch / 14)); }
          if (a & 8) { ctx.fillStyle = col; ctx.fillRect(x, yt + ch / 2, cellw, Math.max(1, ch / 14)); }
          if ((a & 128) && (a & 256)) { ctx.fillStyle = col; ctx.fillRect(x, yt, Math.max(1.5, cw / 6), ch); }
        }
      }
    },
    // The fonts in the program's file system (/usr/share/fonts), registered
    // once under the family, weight and style of their name tables, so canvas
    // text finds the families the program names.
    fonts: function () {
      if (FUI.fontsDone || typeof FS === 'undefined') return;
      FUI.fontsDone = true;
      var walk = function (dir) {
        var names; try { names = FS.readdir(dir); } catch (e) { return; }
        names.forEach(function (n) {
          if (n === '.' || n === '..') return;
          var path = dir + '/' + n;
          if (FS.isDir(FS.stat(path).mode)) { walk(path); return; }
          if (!/\.(ttf|otf)$/i.test(n)) return;
          var bytes = FS.readFile(path), names2 = FUI.fontNames(bytes);
          if (!names2) return;
          var sub = names2[1].toLowerCase();
          var face = new FontFace(names2[0], bytes.slice().buffer, {
            weight: /bold/.test(sub) ? 'bold' : 'normal', style: /italic|oblique/.test(sub) ? 'italic' : 'normal' });
          face.load().then(function (f) { document.fonts.add(f); FUI.request(); }, function () {});
        });
      };
      walk('/usr/share/fonts');
    },
    // Family (name 1) and subfamily (name 2) of a TrueType or OpenType font.
    fontNames: function (b) {
      var u16 = function (o) { return (b[o] << 8) | b[o + 1]; };
      var u32 = function (o) { return ((b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]) >>> 0; };
      var name = 0;
      for (var t = 0; t < u16(4); t++) {
        var r = 12 + 16 * t;
        if (String.fromCharCode(b[r], b[r + 1], b[r + 2], b[r + 3]) === 'name') name = u32(r + 8);
      }
      if (!name) return null;
      var count = u16(name + 2), strings = name + u16(name + 4), found = [null, null];
      for (var i = 0; i < count; i++) {
        var rec = name + 6 + 12 * i, platform = u16(rec), id = u16(rec + 6);
        var len = u16(rec + 8), off = strings + u16(rec + 10);
        if ((id !== 1 && id !== 2) || found[id - 1] !== null && platform !== 3) continue;
        var s = '';
        if (platform === 3 || platform === 0) for (var k = 0; k + 1 < len; k += 2) s += String.fromCharCode(u16(off + k));
        else for (var k2 = 0; k2 < len; k2++) s += String.fromCharCode(b[off + k2]);
        found[id - 1] = s;
      }
      return found[0] ? [found[0], found[1] || 'Regular'] : null;
    },
    drawCanvas: function (el, view, layers, texts, shapes) {
      // The bitmap has device pixels; the element keeps its logical size.
      var dpr = window.devicePixelRatio || 1, w = el._lw || 1, h = el._lh || 1;
      var ctx = el.getContext('2d'), zoom = +view[2], px = +view[3], py = +view[4], fill = +view[5];
      if (el.width !== Math.round(w * dpr) || el.height !== Math.round(h * dpr)) {
        el.width = Math.round(w * dpr); el.height = Math.round(h * dpr);
      }
      ctx.setTransform(1, 0, 0, 1, 0, 0);
      ctx.clearRect(0, 0, el.width, el.height);
      if (fill) { ctx.fillStyle = FUI.colour(fill); ctx.fillRect(0, 0, el.width, el.height); }
      ctx.setTransform(dpr * zoom, 0, 0, dpr * zoom, dpr * px, dpr * py);
      ctx.imageSmoothingEnabled = true; ctx.imageSmoothingQuality = 'high';
      shapes = shapes || [];
      FUI.fonts();
      // Rectangles under the layers: page backgrounds, shading, rules.
      shapes.forEach(function (r) {
        if (r[0] !== 'R') return;
        ctx.fillStyle = FUI.colour(+r[6]);
        ctx.fillRect(+r[2], +r[3], Math.max(+r[4], 1 / zoom), Math.max(+r[5], 1 / zoom));
      });
      el._images = el._images || new Map();
      var used = new Set();
      for (var i = 0; i < layers.length; i++) {
        var l = layers[i], kind = +l[2], slot = +l[3], version = l[4];
        if (kind === 6) {
          // A mesh: drawn with depth on the GPU, then into the canvas in its
          // place among the layers.
          var gl = FUI.mesh(l, el.width, el.height);
          if (gl) {
            ctx.save(); ctx.setTransform(1, 0, 0, 1, 0, 0);
            ctx.drawImage(gl.canvas, 0, 0, el.width, el.height, 0, 0, el.width, el.height);
            ctx.restore();
          }
          continue;
        }
        if (kind === 5) {
          FUI.cells(ctx, l, slot, el._lw || 1);
          continue;
        }
        if (kind === 7) {
          // Sprites: quads cut from a texture, each placed by the transform
          // that takes its texture rectangle to its corners.
          var tex = FUI.image(el, +l[5], l[6], +l[7], +l[8], used), nq = +l[9];
          var cs = FUI.array(Float32Array, slot, 1, 8 * nq), uvs = FUI.array(Float32Array, slot, 3, 8 * nq);
          var op = FUI.array(Uint32Array, slot, 2, nq);
          if (!tex || !cs || !uvs) continue;
          for (var q = 0; q < nq; q++) {
            var o = 8 * q, sx = uvs[o] * tex.w, sy = uvs[o + 1] * tex.h;
            var sw = (uvs[o + 2] - uvs[o]) * tex.w, sh = (uvs[o + 7] - uvs[o + 1]) * tex.h;
            if (sw <= 0 || sh <= 0) continue;
            ctx.save();
            ctx.globalAlpha = op ? ((op[q] >>> 24) & 255) / 255 : 1;
            ctx.transform((cs[o + 2] - cs[o]) / sw, (cs[o + 3] - cs[o + 1]) / sw,
              (cs[o + 6] - cs[o]) / sh, (cs[o + 7] - cs[o + 1]) / sh, cs[o], cs[o + 1]);
            ctx.drawImage(tex.canvas, sx, sy, sw, sh, 0, 0, sw, sh);
            ctx.restore();
          }
          continue;
        }
        if (kind === 4) {
          var iw = +l[5], ih = +l[6], cached = FUI.image(el, slot, version, iw, ih, used);
          if (!cached) continue;
          // Single pixels stretched to a rectangle stay flat (shading).
          ctx.imageSmoothingEnabled = iw > 1 || ih > 1;
          ctx.drawImage(cached.canvas, +l[7], +l[8], +l[9], +l[10]);
          ctx.imageSmoothingEnabled = true;
        } else {
          var vslot = +l[5], nv = +l[6], nc = +l[7], ni = +l[8], width = +l[9], ns = +l[10];
          var xy = FUI.array(Float32Array, vslot, 1, 2 * nv), rgba = FUI.array(Uint32Array, slot, 2, nc);
          if (!xy) continue;
          var colourOf = function (k) { return FUI.colour(rgba && rgba.length ? rgba[Math.min(k, rgba.length - 1)] : -1); };
          if (kind === 2) {
            var idx = FUI.array(Int32Array, slot, 4, ni);
            if (!idx) continue;
            ctx.lineWidth = width / zoom; ctx.lineCap = 'round'; ctx.lineJoin = 'round';
            var paths = new Map();
            for (var s = 0; s + 1 < ni; s += 2) {
              var a = idx[s], b = idx[s + 1], col = colourOf(a), path = paths.get(col);
              if (!path) { path = new Path2D(); paths.set(col, path); }
              path.moveTo(xy[2 * a], xy[2 * a + 1]); path.lineTo(xy[2 * b], xy[2 * b + 1]);
            }
            paths.forEach(function (path, col) { ctx.strokeStyle = col; ctx.stroke(path); });
          } else if (kind === 1) {
            var sizes = FUI.array(Float32Array, slot, 3, ns), world = l[11] === '1', minPx = +l[12];
            for (var p = 0; p < nv; p++) {
              var r = (sizes ? sizes[Math.min(p, sizes.length - 1)] : width) / 2;
              if (!world) r = r / zoom;
              r = Math.max(r, minPx / zoom / 2);
              ctx.fillStyle = colourOf(p); ctx.beginPath(); ctx.arc(xy[2 * p], xy[2 * p + 1], r, 0, 2 * Math.PI); ctx.fill();
            }
          }
        }
      }
      el._images.forEach(function (_, key) { if (!used.has(key)) el._images.delete(key); });
      // Paths (even-odd fills, strokes), then runs of text, over the layers.
      shapes.forEach(function (p) {
        if (p[0] !== 'P') return;
        var c = p[6].split(',').map(Number), path = new Path2D();
        for (var k = 0; k + 1 < c.length; k += 2) (k ? path.lineTo : path.moveTo).call(path, c[k], c[k + 1]);
        if (p[2] === '1') path.closePath();
        var fill = +p[3], stroke = +p[4];
        if (((fill >>> 24) & 255) && c.length >= 6) { ctx.fillStyle = FUI.colour(fill); ctx.fill(path, 'evenodd'); }
        if ((stroke >>> 24) & 255) {
          ctx.strokeStyle = FUI.colour(stroke); ctx.lineWidth = Math.max(+p[5], 1 / zoom); ctx.stroke(path);
        }
      });
      shapes.forEach(function (r) {
        if (r[0] !== 'X') return;
        var size = +r[4], flags = +r[7], scale = +r[8] || 1, x = +r[2], y = +r[3];
        if (size * zoom < 3) return;
        ctx.font = (flags & 2 ? 'italic ' : '') + (flags & 1 ? 'bold ' : '') + size + 'px "' +
          (r[6] || 'sans-serif') + '", sans-serif';
        ctx.fillStyle = FUI.colour(+r[5]);
        ctx.textAlign = 'left'; ctx.textBaseline = 'alphabetic';
        var text = r[9] || '';
        if (scale !== 1) { ctx.save(); ctx.translate(x, y); ctx.scale(scale, 1); ctx.fillText(text, 0, 0); ctx.restore(); }
        else ctx.fillText(text, x, y);
        if (flags & 12) {
          var w = ctx.measureText(text).width * scale, t = Math.max(1 / zoom, size / 16);
          if (flags & 4) ctx.fillRect(x, y + Math.max(1 / zoom, 0.12 * size), w, t);
          if (flags & 8) ctx.fillRect(x, y - 0.28 * size, w, t);
        }
      });
      // Labels at a fixed size, centred below their world point.
      if (texts && texts.length) {
        ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
        ctx.textAlign = 'center'; ctx.textBaseline = 'top';
        texts.forEach(function (t) {
          ctx.font = (+t[4] || 13) + 'px ' + getComputedStyle(el).fontFamily;
          ctx.fillStyle = FUI.colour(+t[5]);
          ctx.fillText(t[6] || '', +t[2] * zoom + px, +t[3] * zoom + py);
        });
      }
    },
    create: function (kind, key, flags) {
      // A chip one can select is a button; a badge is text.
      var tag = kind === 12 && (flags & 1) ? 'button' : FUI.tags[kind] || 'div';
      var el = document.createElement(tag);
      if (tag === 'button') el.type = 'button';
      if (kind === 3) { el.type = 'range'; el.step = 'any'; }
      if (kind === 8) el.type = 'text';
      if (kind === 11) el.size = 12;
      if (kind === 18) el.max = 1;
      if (kind === 5) el.setAttribute('role', 'tab');
      if (kind === 4) {
        var box = document.createElement('input'); box.type = 'checkbox';
        el.appendChild(box); el.appendChild(document.createElement('span'));
      }
      if (kind === 2 || kind === 5) el.type = 'button';
      el.className = 'fui fui-k' + kind;
      el.dataset.key = key;
      return el;
    },
    // Width modes: 0 natural, 1 fixed, 2 fill the container.
    size: function (s, mode, width, inRow) {
      if (mode === 1) { s.width = width + 'px'; s.flex = '0 0 auto'; s.alignSelf = ''; }
      else if (mode === 2) {
        s.width = ''; s.minWidth = '0';
        if (inRow) { s.flex = '1 1 0'; s.alignSelf = ''; } else { s.flex = ''; s.alignSelf = 'stretch'; }
      } else { s.width = ''; s.flex = '0 0 auto'; s.alignSelf = ''; }
    },
    update: function (el, f, inRow) {
      var kind = +f[0], flags = +f[6], style = f[10], text = f[15], body = f[16] || '';
      var s = el.style;
      if (el.dataset.id !== f[1]) { if (f[1]) el.dataset.id = f[1]; else delete el.dataset.id; }
      if (el.dataset.style !== style) el.dataset.style = style;
      if (el.dataset.tone !== f[14]) el.dataset.tone = f[14];
      var emphasis = f[20] || '0';
      if ((el.dataset.emphasis || '0') !== emphasis) {
        if (emphasis !== '0') el.dataset.emphasis = emphasis; else delete el.dataset.emphasis;
      }
      FUI.mark(el, f[18] || '', f[19] || '');
      var px = f[11] + 'px';
      if (s.fontSize !== px) s.fontSize = px;
      FUI.size(s, +f[13], +f[4], inRow);
      if ('disabled' in el) el.disabled = (flags & 2) !== 0;
      if (kind === 2 || kind === 5 || kind === 6 || kind === 7 || kind === 10) s.height = f[5] + 'px';
      if (f[21] && f[21][0] === '1') el.setAttribute('data-file-accept', f[21].slice(1));
      else el.removeAttribute('data-file-accept');
      if ([3, 8, 10, 11, 14, 18].includes(kind) && f[26] && el.getAttribute('aria-label') !== f[26])
        el.setAttribute('aria-label', f[26]);
      switch (kind) {
        case 2:
          FUI.labelled(el, f[23] || '', text);
          if (flags & 512) el.setAttribute('aria-pressed', (flags & 32) ? 'true' : 'false');
          else el.removeAttribute('aria-pressed');
          if (f[22]) { if (el.title !== f[22]) { el.title = f[22]; el.setAttribute('aria-label', f[22]); } }
          else if (el.title) { el.removeAttribute('title'); el.removeAttribute('aria-label'); }
          break;
        case 15:
          // A menu command: its label, its shortcut at the end, a check mark when it toggles.
          if (el._label !== text + '\u001f' + body) {
            el._label = text + '\u001f' + body;
            var name = document.createElement('span');
            name.textContent = text;
            var keys = document.createElement('span');
            keys.className = 'fui-shortcut';
            keys.textContent = body;
            el.replaceChildren(name, keys);
          }
          if (flags & 512) {
            el.setAttribute('role', 'menuitemcheckbox');
            el.setAttribute('aria-checked', (flags & 32) ? 'true' : 'false');
          } else {
            el.setAttribute('role', 'menuitem');
            el.removeAttribute('aria-checked');
          }
          break;
        case 5:
          if (el.textContent !== text) el.textContent = text;
          el.setAttribute('aria-selected', (flags & 32) ? 'true' : 'false');
          break;
        case 12:
          FUI.labelled(el, f[23] || '', text);
          // A person: their colour behind their initials, their name on hover.
          var bg = +f[24] ? FUI.colour(+f[24]) : '';
          if (s.background !== bg) s.background = bg;
          if (f[22]) { if (el.title !== f[22]) { el.title = f[22]; el.setAttribute('aria-label', f[22]); } }
          else if (el.title) { el.removeAttribute('title'); el.removeAttribute('aria-label'); }
          if (el.tagName === 'BUTTON') el.setAttribute('aria-pressed', (flags & 32) ? 'true' : 'false');
          break;
        case 13:
          if (el._d !== f[23]) { el._d = f[23]; el.replaceChildren(FUI.svg(f[23] || '', f[4])); }
          s.width = s.height = f[4] + 'px';
          if (f[22]) { el.setAttribute('role', 'img'); el.setAttribute('aria-label', f[22]); el.title = f[22]; }
          else { el.removeAttribute('role'); el.removeAttribute('aria-label'); el.removeAttribute('title'); }
          break;
        case 14:
          if (el._body !== body) {
            el._body = body;
            el.replaceChildren(...body.split('\n').filter(Boolean).map(function (name, i) {
              var option = document.createElement('option');
              option.value = String(i + 1); option.textContent = name; return option;
            }));
          }
          var chosen = String(Math.round(+f[7]));
          if (el.value !== chosen) el.value = chosen === '0' ? '' : chosen;
          s.height = f[5] + 'px';
          break;
        case 3:
          el.min = f[8]; el.max = f[9];
          if (+f[7] !== +el._reported && +el.value !== +f[7]) el.value = f[7];
          break;
        case 18:
          el.value = +f[7];
          break;
        case 4:
          el.firstChild.checked = (flags & 32) !== 0;
          if (el.lastChild.textContent !== text) el.lastChild.textContent = text;
          break;
        case 6:
          el._x = +f[2]; el._y = +f[3];
          el._lw = +f[4]; el._lh = +f[5];
          el.style.width = el._lw + 'px';
          el._keys = (flags & 1024) !== 0;
          // Without the attribute focus() does nothing, so ui_focus would not reach it.
          if (el._keys) el.setAttribute('tabindex', '-1');
          break;
        case 11:
          if (el._body !== body) {
            el._body = body;
            el.replaceChildren(...body.trimEnd().split('\n').filter(Boolean).map(function (name, i) {
              var option = document.createElement('option');
              option.value = String(i + 1); option.textContent = name; return option;
            }));
          }
          el.value = String(Math.round(+f[7]));
          el.size = Math.max(3, Math.round(+f[5] / 24));
          break;
        case 7:
          if (el.textContent !== body) el.textContent = body;
          break;
        case 9:
          if (el.textContent !== text) el.textContent = text;
          if (el.getAttribute('href') !== body) el.setAttribute('href', body);
          el.classList.toggle('fui-ellipsis', (flags & 64) !== 0);
          break;
        case 8:
        case 10:
          // The field edits natively; the runtime's value is shown only when
          // the application changed it (it differs from what the field said),
          // and never over a newer text that the next frame takes.
          if (body !== el._reported && el.value !== body && !FUI.isReporting(el)) { el.value = body; el._reported = body; }
          if (el.placeholder !== text) el.placeholder = text;
          if (kind === 8) {
            var type = (flags & 4096) ? 'password' : 'text';
            if (el.type !== type) { el.type = type; el.autocomplete = 'off'; }
          }
          break;
        default:
          FUI.text(el, text, f[17] || '', (flags & 2048) !== 0);
          el.classList.toggle('fui-ellipsis', (flags & 64) !== 0);
      }
      // Applied once the element is in the page (fortui_web_present).
      if ((flags & 8) && kind !== 1 && kind !== 7) FUI.toFocus = kind === 4 ? el.firstChild : el;
      if (flags & 256) FUI.toReveal = el;
    },
    // The style name as data-look and the page address as the element's id.
    mark: function (el, look, anchor) {
      if ((el.dataset.look || '') !== look) { if (look) el.dataset.look = look; else delete el.dataset.look; }
      if (el.id !== anchor) { if (anchor) el.id = anchor; else el.removeAttribute('id'); }
    },
    // Plain text, or runs of rich text as spans (ends are UTF-8 byte offsets).
    text: function (el, text, runs, links) {
      if (el._text === text && el._runs === runs && el._links === links) return;
      el._text = text; el._runs = runs; el._links = links;
      if (!runs) { el.textContent = text; return; }
      var bytes = new TextEncoder().encode(text), dec = new TextDecoder(), at = 0;
      var frag = document.createDocumentFragment();
      runs.split(',').forEach(function (r, k) {
        var p = r.split(':'), end = Math.min(+p[0], bytes.length);
        if (end <= at) return;
        // An empty address makes an anchor a link that the keyboard reaches too.
        var link = links && p[1] === '14', span = document.createElement(link ? 'a' : 'span');
        if (link) { span.href = ''; span.dataset.run = String(k + 1); }
        span.textContent = dec.decode(bytes.subarray(at, end));
        if (p[1] !== '0') span.dataset.t = p[1];
        frag.appendChild(span);
        at = end;
      });
      if (at < bytes.length) frag.appendChild(document.createTextNode(dec.decode(bytes.subarray(at))));
      el.replaceChildren(frag);
    },
    chooseFile: function (el) {
      // click() stays inside the trusted button handler, including keyboard activation.
      if (FUI.filePicker) return;
      var input = document.createElement('input');
      input.type = 'file'; input.accept = el.getAttribute('data-file-accept') || '';
      input.hidden = true; document.body.appendChild(input);
      var token = ++FUI.fileSequence, id = el.dataset.id;
      FUI.filePicker = input;
      function finish() { input.remove(); if (FUI.filePicker === input) FUI.filePicker = null; }
      input.addEventListener('cancel', function () {
        if (token === FUI.fileSequence && FUI.root) FUI.host(FUI.HOST.value, el, '');
        finish();
      }, { once: true });
      input.addEventListener('change', async function () {
        var file = input.files[0];
        if (!file) { finish(); return; }
        try {
          var bytes = new Uint8Array(await file.arrayBuffer());
          if (token !== FUI.fileSequence || !FUI.root || !el.isConnected || el.dataset.id !== id) return;
          var dir = '/fortui-selected-' + token;
          FS.mkdir(dir);
          var path = dir + '/' + file.name.replace(/[\/\x00-\x1f]/g, '_');
          FS.writeFile(path, bytes);
          FUI.host(FUI.HOST.value, el, path);
        } catch (error) {
          FUI.host(FUI.HOST.value, el, '');
          console.error('File selection failed', error);
        } finally { finish(); }
      }, { once: true });
      input.click();
    },
    box: function (el, b) {
      var kind = +b[1], s = el.style;
      // Containers are keyed by their place in the frame: one that now holds
      // a container of another kind starts from no inline style.
      if (el._kind !== kind) {
        el.removeAttribute('style'); el._kind = kind;
        el._atEnd = undefined; el._stick = el._reports = false;
      }
      el.className = 'fui-box ' + (kind === 2 || kind === 3 ? 'fui-row' : 'fui-col') +
        (+b[5] > 0 ? ' fui-centred' : '') + (b[10] === '1' ? ' fui-wrap' : '');
      var gap = b[4] + 'px';
      if (s.gap !== gap) s.gap = gap;
      s.minHeight = +b[5] > 0 ? b[5] + 'px' : '';
      if (kind === 4 && +b[6] >= 0) { s.width = b[6] + 'px'; s.flex = '0 0 auto'; }
      if ((b[7] || '') !== (el.dataset.box || '')) { if (b[7]) el.dataset.box = b[7]; else delete el.dataset.box; }
      if (kind === 5) {
        el.setAttribute('role', 'dialog'); el.setAttribute('aria-modal', 'true');
        el.setAttribute('aria-label', b[15] || 'Open file');
        s.width = +b[6] > 0 ? 'min(' + b[6] + 'px, calc(100vw - 32px))' : '';
      } else { el.removeAttribute('role'); el.removeAttribute('aria-modal'); el.removeAttribute('aria-label'); }
      // Scroll containers: the viewport, the space of rows not composed, and
      // whether the view follows the end or the runtime wants the offset.
      el.classList.toggle('fui-scroll', kind === 6);
      el.classList.toggle('fui-popup', kind === 7);
      el.classList.toggle('fui-toasts', kind === 8);
      el.classList.toggle('fui-overlay', kind === 9);
      if (kind === 6) {
        s.height = b[11] + 'px';
        s.setProperty('--fui-before', (+b[12] || 0) + 'px');
        s.setProperty('--fui-after', (+b[13] || 0) + 'px');
        el._stick = (+b[14] & 1) !== 0;
        el._reports = (+b[14] & 2) !== 0;
        if (el._atEnd === undefined) el._atEnd = true;
      }
      if (kind === 7) { el.setAttribute('role', 'menu'); FUI.popups.push(el); }
      // Floats of the root (an overlay, a bubble or menu the application
      // places) stand where fortui's layout puts them, as its canvases do;
      // popups inside a container open below their owner.
      if ((kind === 7 || kind === 9) && +b[2] === 0 && b[16] !== undefined) {
        if (getComputedStyle(FUI.root).position === 'static') FUI.root.style.position = 'relative';
        s.position = 'absolute'; s.left = b[16] + 'px'; s.top = b[17] + 'px';
        s.right = s.bottom = 'auto'; s.minWidth = '0';
      } else if (s.left) {
        s.position = s.left = s.top = s.right = s.bottom = s.minWidth = '';
      }
      else if (el.getAttribute('role') === 'menu') el.removeAttribute('role');
      if (kind === 8) el.setAttribute('role', 'status');
      else if (el.getAttribute('role') === 'status') el.removeAttribute('role');
      FUI.mark(el, b[8] || '', b[9] || '');
    },
  },

  // The page is told of changes (fortui_web_events), so no timer asks.
  fortui_appearance_watch: function (wake) { return 1; },
  fortui_system_appearance: function () {
    return window.matchMedia('(prefers-color-scheme: dark)').matches ? 1 : 2;
  },
  // The application's theme as data-theme on the root ('' keeps the page's look).
  fortui_web_theme__deps: ['$FUI'],
  fortui_web_theme: function (ptr, n) {
    var name = n > 0 ? UTF8ToString(ptr, n) : '';
    if (!FUI.root) return;
    if (name) FUI.root.dataset.theme = name; else delete FUI.root.dataset.theme;
  },
  fortui_web_init__deps: ['$FUI', '$runtimeKeepalivePush'],
  fortui_web_init: function (ptr, n) {
    if (typeof document === 'undefined') return 1;
    var id = n > 0 ? UTF8ToString(ptr, n) : '';
    var host = id ? document.getElementById(id) : document.body;
    if (!host) return 1;
    // A page rendered by the server already holds the root and its elements.
    var root = host.querySelector(':scope > .fui-root');
    if (!root) {
      root = document.createElement('div');
      root.className = 'fui-root fui-box fui-col';
      host.appendChild(root);
    }
    root.querySelectorAll('[data-key]').forEach(function (el) { FUI.els.set(el.dataset.key, el); });
    // The program's main returns (and calls exit) once it has registered the
    // application; the runtime stays for the frames the browser drives.
    runtimeKeepalivePush();
    FUI.root = root;
    FUI.install();
    FUI.resize();
    // The first frame runs once main has registered the application.
    setTimeout(function () { FUI.started = true; FUI.request(); }, 0);
    return 0;
  },

  fortui_web_shutdown__deps: ['$FUI'],
  fortui_web_shutdown: function () {
    ++FUI.fileSequence;
    if (FUI.filePicker) { FUI.filePicker.remove(); FUI.filePicker = null; }
    if (FUI.root) FUI.root.remove();
    FUI.root = null;
    FUI.els.clear();
  },

  fortui_web_events__deps: ['$FUI'],
  fortui_web_events: function (evPtr, cap, textPtr, textCap) {
    var n = 0, used = 0, base = evPtr >> 2, enc = new TextEncoder();
    while (FUI.events.length > 0 && n < cap) {
      var e = FUI.events[0];
      if (e[0] === 5) {
        var bytes = enc.encode(e[2]);
        if (used + bytes.length > textCap) break;
        HEAPU8.set(bytes, textPtr + used);
        e = [5, e[1], used, bytes.length];
        used += bytes.length;
      }
      FUI.events.shift();
      for (var j = 0; j < 9; j++) HEAPF32[base + 9 * n + j] = e[j] || 0;
      n++;
    }
    return n;
  },

  fortui_web_now: function () { return performance.now() / 1000; },
  // Network service (fortui_web_net.f90): fetch and EventSource; each outcome
  // is copied into the Fortran queue and wakes a frame.
  $FUINET__deps: ['$FUI'],
  $FUINET: {
    open: new Map(),
    deliver: function (id, kind, failed, code, data) {
      var bytes = typeof data === 'string' ? new TextEncoder().encode(data) : data;
      var p = Module._fortui_web_net_deliver(id, kind, failed, code, bytes.length);
      if (p && bytes.length) HEAPU8.set(bytes, p);
      FUI.wakeUp();
    },
  },
  fortui_web_net_start__deps: ['$FUINET', '$UTF8ToString'],
  fortui_web_net_start: function (id, m, nm, u, nu, b, nb, c, nc, stream, h, nh, again) {
    var method = UTF8ToString(m, nm), url = UTF8ToString(u, nu), headers = {};
    UTF8ToString(h, nh).split('\r\n').forEach(function (line) {
      var k = line.indexOf(':');
      if (k > 0) headers[line.slice(0, k).trim()] = line.slice(k + 1).trim();
    });
    if (stream && (!again || method !== 'GET' || nh > 0)) {
      // A stream answering one request (a POST, or with headers): read with
      // fetch, split into server-sent events here, ended once with kind 5.
      var sctl = new AbortController(), sinit = { method: method, signal: sctl.signal, headers: headers };
      sinit.headers['Accept'] = 'text/event-stream';
      if (method !== 'GET' && method !== 'HEAD') {
        sinit.body = HEAPU8.slice(b, b + nb);
        sinit.headers['Content-Type'] = UTF8ToString(c, nc);
      }
      FUINET.open.set(id, sctl);
      fetch(url, sinit).then(function (r) {
        if (!r.ok) {
          return r.text().then(function (t) {
            if (FUINET.open.delete(id)) FUINET.deliver(id, 4, 1, r.status, 'answered ' + r.status + ' ' + t.slice(0, 300));
          });
        }
        FUINET.deliver(id, 3, 0, 0, '');
        var reader = r.body.getReader(), dec = new TextDecoder(), buf = '';
        var pump = function () {
          return reader.read().then(function (res) {
            if (!FUINET.open.has(id)) return;
            if (!res.done) buf += dec.decode(res.value, { stream: true });
            var cut;
            while ((cut = buf.search(/\r?\n\r?\n/)) >= 0) {
              var block = buf.slice(0, cut), data = [];
              buf = buf.slice(cut).replace(/^\r?\n\r?\n/, '');
              block.split(/\r?\n/).forEach(function (l) {
                if (l.indexOf('data:') === 0) data.push(l.slice(5).replace(/^ /, ''));
              });
              if (data.length) FUINET.deliver(id, 2, 0, 0, data.join('\n'));
            }
            if (res.done) { FUINET.open.delete(id); FUINET.deliver(id, 5, 0, 0, ''); return; }
            return pump();
          });
        };
        return pump();
      }).catch(function (e) {
        if (FUINET.open.delete(id)) FUINET.deliver(id, 4, 1, 0, String(e));
      });
      return;
    }
    if (stream) {
      var es = new EventSource(url);
      FUINET.open.set(id, es);
      es.onopen = function () { FUINET.deliver(id, 3, 0, 0, ''); };
      es.onmessage = function (e) { FUINET.deliver(id, 2, 0, 0, e.data); };
      es.onerror = function () { FUINET.deliver(id, 4, es.readyState === 2 ? 1 : 0, 0, ''); };
      return;
    }
    var ctl = new AbortController(), init = { method: method, signal: ctl.signal };
    FUINET.open.set(id, ctl);
    init.headers = headers;
    if (method !== 'GET' && method !== 'HEAD') {
      init.body = HEAPU8.slice(b, b + nb);
      init.headers['Content-Type'] = UTF8ToString(c, nc);
    }
    fetch(url, init)
      .then(function (r) {
        return r.arrayBuffer().then(function (a) {
          if (FUINET.open.delete(id)) FUINET.deliver(id, 1, 0, r.status, new Uint8Array(a));
        });
      })
      .catch(function (e) {
        if (FUINET.open.delete(id)) FUINET.deliver(id, 1, 1, 0, String(e));
      });
  },
  fortui_web_net_cancel__deps: ['$FUINET'],
  fortui_web_net_cancel: function (id) {
    var h = FUINET.open.get(id);
    if (!h) return;
    FUINET.open.delete(id);
    if (h.close) h.close(); else h.abort();
  },
  fortui_web_locale__deps: ['$stringToUTF8', '$lengthBytesUTF8'],
  fortui_web_locale: function (buf, cap) {
    var tag = navigator.language || '';
    stringToUTF8(tag, buf, cap);
    return Math.min(lengthBytesUTF8(tag), cap - 1);
  },
  fortui_web_url_param__deps: ['$UTF8ToString', '$stringToUTF8', '$lengthBytesUTF8'],
  fortui_web_url_param: function (name, n, buf, cap) {
    var v = new URLSearchParams(location.search).get(UTF8ToString(name, n)) || '';
    stringToUTF8(v, buf, cap);
    return Math.min(lengthBytesUTF8(v), cap - 1);
  },
  fortui_web_fullscreen: function (on) {
    var d = document, done = function () { };
    if (on && !d.fullscreenElement && d.documentElement.requestFullscreen)
      d.documentElement.requestFullscreen().catch(done);
    else if (!on && d.fullscreenElement && d.exitFullscreen)
      d.exitFullscreen().catch(done);
  },
  fortui_web_clipboard_set__deps: ['$UTF8ToString'],
  fortui_web_clipboard_set: function (ptr, n) {
    var t = UTF8ToString(ptr, n);
    function fallback() {
      var a = document.createElement('textarea');
      a.value = t; a.style.position = 'fixed'; a.style.opacity = '0';
      document.body.appendChild(a); a.select();
      try { document.execCommand('copy'); } catch (e) { }
      a.remove();
    }
    if (navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(t).catch(fallback);
    else fallback();
  },
  fortui_web_set_url_param__deps: ['$UTF8ToString'],
  fortui_web_set_url_param: function (name, n, value, nv, push) {
    var u = new URL(location.href), k = UTF8ToString(name, n), v = UTF8ToString(value, nv);
    if (v) u.searchParams.set(k, v); else u.searchParams.delete(k);
    if (u.href === location.href) return;
    if (push) history.pushState(null, '', u); else history.replaceState(null, '', u);
  },
  fortui_web_location__deps: ['$stringToUTF8', '$lengthBytesUTF8'],
  fortui_web_location: function (buf, cap) {
    stringToUTF8(location.href, buf, cap);
    return Math.min(lengthBytesUTF8(location.href), cap - 1);
  },
  // Values kept between visits: localStorage, under "fortui:" + key.
  fortui_web_store_get__deps: ['$UTF8ToString', '$stringToUTF8', '$lengthBytesUTF8'],
  fortui_web_store_get: function (key, n, buf, cap) {
    var v = '';
    try { v = localStorage.getItem('fortui:' + UTF8ToString(key, n)) || ''; } catch (e) { v = ''; }
    if (cap > 0) stringToUTF8(v, buf, cap);
    return lengthBytesUTF8(v);
  },
  fortui_web_store_set__deps: ['$UTF8ToString'],
  fortui_web_store_set: function (key, n, value, nv) {
    try {
      var k = 'fortui:' + UTF8ToString(key, n), v = UTF8ToString(value, nv);
      if (v) localStorage.setItem(k, v); else localStorage.removeItem(k);
    } catch (e) { }
  },
  fortui_web_offer_file__deps: ['$FUI'],
  fortui_web_offer_file: function (ptr) {
    var path = UTF8ToString(ptr), data = FS.readFile(path);
    var url = URL.createObjectURL(new Blob([data])), a = document.createElement('a');
    a.href = url; a.download = path.split('/').pop(); document.body.appendChild(a); a.click(); a.remove();
    setTimeout(function () { URL.revokeObjectURL(url); }, 30000);
  },

  // One timer for the next due frame (ms), replacing the previous one; -1 cancels.
  fortui_web_wake_after__deps: ['$FUI'],
  fortui_web_wake_after: function (ms) {
    if (FUI.timer) { clearTimeout(FUI.timer); FUI.timer = 0; }
    if (ms >= 0) FUI.timer = setTimeout(function () { FUI.timer = 0; FUI.request(); }, ms);
  },

  fortui_web_present__deps: ['$FUI'],
  fortui_web_present: function (ptr, n) {
    var records = UTF8ToString(ptr, n).split('\x1e');
    var boxes = [null], nodes = [], anon = {}, views = [], layers = [], texts = [], shapes = [], nodeEls = [];
    for (var i = 0; i < records.length; i++) {
      if (records[i] === '') continue;
      var f = records[i].split('\x1f');
      if (f[0] === 'B') boxes.push(f);
      else if (f[0] === 'V') views.push(f);
      else if (f[0] === 'L') layers.push(f);
      else if (f[0] === 'T') texts.push(f);
      else if (f[0] === 'R' || f[0] === 'P' || f[0] === 'X') shapes.push(f);
      else nodes.push(f);
    }
    var seen = new Set(), children = boxes.map(function () { return []; });
    var boxEl = [FUI.root];
    FUI.popups = [];
    for (var b = 1; b < boxes.length; b++) {
      var key = 'b' + b, el = FUI.els.get(key);
      if (!el) { el = document.createElement('div'); el.dataset.key = key; FUI.els.set(key, el); }
      FUI.box(el, boxes[b]);
      boxEl.push(el);
      seen.add(key);
      children[+boxes[b][2]].push([2 * +boxes[b][3] + 1, b, el]);
    }
    for (var k = 0; k < nodes.length; k++) {
      var f2 = nodes[k], nkey = f2[0] + ':' + f2[1];
      if (f2[1] === '') { anon[f2[0]] = (anon[f2[0]] || 0) + 1; nkey += '~' + anon[f2[0]]; }
      var nel = FUI.els.get(nkey);
      if (!nel) { nel = FUI.create(+f2[0], nkey, +f2[6]); FUI.els.set(nkey, nel); }
      var parent = +f2[12], pkind = parent > 0 ? +boxes[parent][1] : 1;
      FUI.update(nel, f2, pkind === 2 || pkind === 3);
      nodeEls[k + 1] = nel;
      seen.add(nkey);
      children[parent].push([2 * (k + 1), 0, nel]);
    }
    // Place every element in its container, in composition order; moving
    // only what is out of place keeps focus and selection where they are.
    for (var p = 0; p < children.length; p++) {
      var list = children[p].sort(function (a, c) { return a[0] - c[0] || a[1] - c[1]; });
      var host = boxEl[p];
      for (var q = 0; q < list.length; q++) {
        if (host.children[q] !== list[q][2]) host.insertBefore(list[q][2], host.children[q] || null);
      }
    }
    FUI.els.forEach(function (el, key) {
      if (!seen.has(key)) { el.remove(); FUI.els.delete(key); }
    });
    // A view at the end of a sticking scroll container stays there.
    for (var sb = 1; sb < boxEl.length; sb++) {
      var se = boxEl[sb];
      if (se._stick && se._atEnd && se.classList.contains('fui-scroll')) se.scrollTop = se.scrollHeight;
    }
    for (var v = 0; v < views.length; v++) {
      var cel = nodeEls[+views[v][1]];
      if (cel && cel.getContext) FUI.drawCanvas(cel, views[v], layers.filter(function (l) { return l[1] === views[v][1]; }),
        texts.filter(function (t) { return t[1] === views[v][1]; }),
        shapes.filter(function (t) { return t[1] === views[v][1]; }));
    }
    var focus = FUI.toFocus, reveal = FUI.toReveal;
    FUI.toFocus = FUI.toReveal = null;
    // The keyboard field holds the focus for its canvas.
    if (focus && focus._keys && document.activeElement === FUI.proxy) focus = null;
    // Also in a window without the focus: the element then has it when the
    // window gets it.
    if (focus && document.activeElement !== focus && focus.focus) focus.focus({ preventScroll: true });
    var ahead = FUI.ahead;
    FUI.ahead = null;
    if (ahead && ahead.length && focus && (focus.tagName === 'TEXTAREA' ||
        (focus.tagName === 'INPUT' && /^(text|search|url|tel|email|password)$/.test(focus.type)))) {
      // After this frame's step has returned to the browser.
      Promise.resolve().then(function () {
        focus.setRangeText(ahead.join(''), focus.selectionStart, focus.selectionEnd, 'end');
        focus.dispatchEvent(new Event('input', { bubbles: true }));
      });
    }
    // ui_reveal: the least scrolling that shows the element, at once.
    if (reveal) reveal.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior: 'instant' });
  },
});
