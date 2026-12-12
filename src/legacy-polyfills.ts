// Small runtime polyfills core-js does not provide, for iOS 15/16 WKWebView.
// Everything else (Promise.withResolvers, .at, Object.hasOwn, structuredClone, ArrayBuffer.transfer…)
// is injected from core-js by usage: @vitejs/plugin-legacy for the app, worker-core-js-usage for workers.
/* eslint-disable @typescript-eslint/no-explicit-any */

const g: any = globalThis as any;

function define(target: any, name: string, value: unknown): void {
  if (!target || typeof target[name] !== "undefined") return;
  try {
    Object.defineProperty(target, name, { value, writable: true, configurable: true, enumerable: false });
  } catch {
    // ignore
  }
}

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
      for (const s of signals) s.removeEventListener("abort", onAbort);
      ac.abort((ev.target as any).reason);
    };
    for (const s of signals) s.addEventListener("abort", onAbort);
    return ac.signal;
  });
}

export {};
