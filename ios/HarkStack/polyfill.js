// iOS 15.0-targeted polyfills for the Hark login page (original code).
// Safari 15.1 lacks several ES2022+ methods that modern frontends use;
// syntax-level features (e.g. static blocks) cannot be polyfilled.
// Injected at document start, main frame only.
(function () {
  'use strict';
  function def(obj, name, value) {
    if (obj && !(name in obj)) {
      try { Object.defineProperty(obj, name, { value: value, writable: true, configurable: true }); } catch (e) {}
    }
  }
  // Object.hasOwn (Safari 15.4+)
  def(Object, 'hasOwn', function (o, p) { return Object.prototype.hasOwnProperty.call(Object(o), p); });
  // Array/String/TypedArray .at (Safari 15.4+)
  function at(n) {
    n = Math.trunc(n) || 0;
    if (n < 0) n += this.length;
    return (n < 0 || n >= this.length) ? undefined : this[n];
  }
  def(Array.prototype, 'at', at);
  def(String.prototype, 'at', at);
  // findLast / findLastIndex (Safari 16+)
  def(Array.prototype, 'findLast', function (cb, thisArg) {
    for (var i = this.length - 1; i >= 0; i--) {
      if (cb.call(thisArg, this[i], i, this)) return this[i];
    }
    return undefined;
  });
  def(Array.prototype, 'findLastIndex', function (cb, thisArg) {
    for (var i = this.length - 1; i >= 0; i--) {
      if (cb.call(thisArg, this[i], i, this)) return i;
    }
    return -1;
  });
  // structuredClone (Safari 15.4+) — JSON fallback for plain data
  def(window, 'structuredClone', function (v) {
    return v === undefined ? undefined : JSON.parse(JSON.stringify(v));
  });
  // crypto.randomUUID (Safari 15.4+)
  if (window.crypto && !window.crypto.randomUUID) {
    try {
      window.crypto.randomUUID = function () {
        var b = new Uint8Array(16);
        window.crypto.getRandomValues(b);
        b[6] = (b[6] & 0x0f) | 0x40;
        b[8] = (b[8] & 0x3f) | 0x80;
        var h = Array.prototype.map.call(b, function (x) {
          return ('0' + x.toString(16)).slice(-2);
        }).join('');
        return h.slice(0, 8) + '-' + h.slice(8, 12) + '-' + h.slice(12, 16) + '-' +
               h.slice(16, 20) + '-' + h.slice(20);
      };
    } catch (e) {}
  }
  // URL.canParse (Safari 17+)
  def(URL, 'canParse', function (u, base) {
    try { new URL(u, base); return true; } catch (e) { return false; }
  });
  // Promise.withResolvers (Safari 17.4+)
  def(Promise, 'withResolvers', function () {
    var resolve, reject;
    var promise = new Promise(function (res, rej) { resolve = res; reject = rej; });
    return { promise: promise, resolve: resolve, reject: reject };
  });
  // Object.groupBy / Map.groupBy (Safari 17.4+)
  def(Object, 'groupBy', function (items, cb) {
    var out = Object.create(null);
    var i = 0;
    for (var item of items) {
      var key = String(cb(item, i++));
      (out[key] = out[key] || []).push(item);
    }
    return out;
  });
  // Array.fromAsync (Safari 16.4+)
  def(Array, 'fromAsync', function (source, mapFn, thisArg) {
    var items = [];
    var iter = source[Symbol.asyncIterator] ? source[Symbol.asyncIterator]() : null;
    if (!iter) return Promise.resolve(Array.from(source, mapFn, thisArg));
    function step(i) {
      return iter.next().then(function (r) {
        if (r.done) return items;
        items.push(mapFn ? mapFn.call(thisArg, r.value, i) : r.value);
        return step(i + 1);
      });
    }
    return step(0);
  });
  // String.prototype.replaceAll exists since 13.1; guard anyway.
  def(String.prototype, 'replaceAll', function (search, replacement) {
    if (search instanceof RegExp) {
      if (!search.global) throw new TypeError('replaceAll must be called with a global RegExp');
      return this.replace(search, replacement);
    }
    return this.split(String(search)).join(String(replacement));
  });
  // globalThis (13+) guard
  if (typeof window.globalThis === 'undefined') { window.globalThis = window; }
})();
