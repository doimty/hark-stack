// Runtime polyfills for iOS 15.0–16.x WKWebView (Safari 15/16).
// pdf.js 6.x "legacy" build polyfills some APIs via core-js but still calls these directly.
// Imported first by the app entry and by the pdf.js worker wrapper (src/pdf-worker.ts).
/* eslint-disable @typescript-eslint/no-explicit-any */

const g: any = globalThis as any;

function define(target: any, name: string, value: unknown): void {
  if (!target || typeof target[name] !== "undefined") return;
  try {
    Object.defineProperty(target, name, { value, writable: true, configurable: true, enumerable: false });
  } catch {
    // ignore: frozen/foreign prototypes
  }
}

// Promise.withResolvers (Safari 17.4)
define(Promise, "withResolvers", function withResolvers<T>() {
  let resolve!: (v: T | PromiseLike<T>) => void;
  let reject!: (r?: unknown) => void;
  const promise = new Promise<T>((res, rej) => {
    resolve = res;
    reject = rej;
  });
  return { promise, resolve, reject };
});

// Object.hasOwn (Safari 15.4)
define(Object, "hasOwn", function hasOwn(obj: object, key: PropertyKey): boolean {
  return Object.prototype.hasOwnProperty.call(Object(obj), key);
});

// .at() (Safari 15.4)
function at(this: any, index: number): unknown {
  const len = this.length >>> 0;
  let i = Math.trunc(Number(index)) || 0;
  if (i < 0) i += len;
  if (i < 0 || i >= len) return undefined;
  return typeof this === "string" ? this.charAt(i) : this[i];
}
const typedArrayProto = g.Uint8Array ? Object.getPrototypeOf(Uint8Array.prototype) : null;
define(Array.prototype, "at", at);
define(String.prototype, "at", function (this: string, index: number) {
  return at.call(String(this), index);
});
define(typedArrayProto, "at", at);

// findLast / findLastIndex (Safari 15.4)
function findLastIndex(this: any, pred: (v: any, i: number, a: any) => unknown, thisArg?: unknown): number {
  for (let i = (this.length >>> 0) - 1; i >= 0; i--) {
    if (pred.call(thisArg, this[i], i, this)) return i;
  }
  return -1;
}
function findLast(this: any, pred: (v: any, i: number, a: any) => unknown, thisArg?: unknown): unknown {
  const i = findLastIndex.call(this, pred, thisArg);
  return i === -1 ? undefined : this[i];
}
define(Array.prototype, "findLastIndex", findLastIndex);
define(Array.prototype, "findLast", findLast);
define(typedArrayProto, "findLastIndex", findLastIndex);
define(typedArrayProto, "findLast", findLast);

// Array.prototype.toSpliced (Safari 16)
define(Array.prototype, "toSpliced", function toSpliced(this: any[], ...args: any[]) {
  const copy = Array.prototype.slice.call(this);
  (copy.splice as any)(...args);
  return copy;
});

// ArrayBuffer.prototype.transfer / transferToFixedLength (Safari 18): copy semantics are enough here.
function transferCopy(this: ArrayBuffer, newLength?: number): ArrayBuffer {
  const len = newLength === undefined ? this.byteLength : Math.max(0, Math.trunc(newLength));
  if (len <= this.byteLength) return this.slice(0, len);
  const out = new ArrayBuffer(len);
  new Uint8Array(out).set(new Uint8Array(this));
  return out;
}
define(ArrayBuffer.prototype, "transferToFixedLength", transferCopy);
define(ArrayBuffer.prototype, "transfer", transferCopy);

// crypto.randomUUID (Safari 15.4)
if (g.crypto && typeof g.crypto.getRandomValues === "function") {
  define(g.crypto, "randomUUID", function randomUUID(): string {
    const b = g.crypto.getRandomValues(new Uint8Array(16));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    const h = Array.from(b, (x: number) => x.toString(16).padStart(2, "0")).join("");
    return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`;
  });
}

// AbortSignal.any (Safari 17.4)
if (g.AbortSignal && g.AbortController) {
  define(g.AbortSignal, "any", function any(signals: AbortSignal[]): AbortSignal {
    const ac = new AbortController();
    for (const s of signals) {
      if (s.aborted) {
        ac.abort((s as any).reason);
        return ac.signal;
      }
    }
    const onAbort = (ev: Event) => {
      const src = ev.target as AbortSignal;
      for (const s of signals) s.removeEventListener("abort", onAbort);
      ac.abort((src as any).reason);
    };
    for (const s of signals) s.addEventListener("abort", onAbort);
    return ac.signal;
  });
}

// structuredClone (Safari 15.4): synchronous deep copy of the plain data pdf.js clones.
if (typeof g.structuredClone !== "function") {
  const cloneValue = (value: any, seen: Map<any, any>): any => {
    if (value === null || typeof value !== "object") return value;
    if (seen.has(value)) return seen.get(value);
    if (value instanceof Date) return new Date(value.getTime());
    if (value instanceof RegExp) return new RegExp(value.source, value.flags);
    if (value instanceof ArrayBuffer) {
      const c = value.slice(0);
      seen.set(value, c);
      return c;
    }
    if (ArrayBuffer.isView(value)) {
      if (value instanceof DataView) {
        const c = new DataView(value.buffer.slice(0), value.byteOffset, value.byteLength);
        seen.set(value, c);
        return c;
      }
      const c = (value as any).slice();
      seen.set(value, c);
      return c;
    }
    if (value instanceof Map) {
      const c = new Map();
      seen.set(value, c);
      value.forEach((v, k) => c.set(cloneValue(k, seen), cloneValue(v, seen)));
      return c;
    }
    if (value instanceof Set) {
      const c = new Set();
      seen.set(value, c);
      value.forEach((v) => c.add(cloneValue(v, seen)));
      return c;
    }
    if (Array.isArray(value)) {
      const c: any[] = [];
      seen.set(value, c);
      for (let i = 0; i < value.length; i++) c[i] = cloneValue(value[i], seen);
      return c;
    }
    const proto = Object.getPrototypeOf(value);
    if (proto !== Object.prototype && proto !== null) {
      // Host objects (ImageBitmap, Blob, …) cannot be copied synchronously; share the reference.
      return value;
    }
    const c: any = proto === null ? Object.create(null) : {};
    seen.set(value, c);
    for (const k of Object.keys(value)) c[k] = cloneValue(value[k], seen);
    return c;
  };
  g.structuredClone = function structuredClone(value: unknown): unknown {
    return cloneValue(value, new Map());
  };
}

export {};
