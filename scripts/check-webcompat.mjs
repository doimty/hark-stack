#!/usr/bin/env node
// Verifies the built frontend (dist/) can run on the oldest WebKit we ship to (iOS 15.0 / Safari 15.0).
// 1) syntax: every JS file must parse/compile for esbuild target safari15 without lowering errors
// 2) runtime APIs: for each API missing in Safari 15.0 that a bundle references, remove it from this
//    Node runtime, load that bundle's polyfill scripts, and require that the API exists afterwards.
import { readdirSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { execFileSync } from "node:child_process";
import { buildSync, transformSync } from "esbuild";
import { rmSync } from "node:fs";

const dist = resolve(process.argv[2] ?? "dist");
const assets = join(dist, "assets");
const files = readdirSync(assets).filter((f) => f.endsWith(".js") && !f.startsWith("__"));
let failed = false;

for (const f of files) {
  try {
    transformSync(readFileSync(join(assets, f), "utf8"), { target: "safari15", format: "esm", loader: "js" });
  } catch (e) {
    failed = true;
    console.error(`✗ syntax not supported by Safari 15: ${f}\n${e.message}`);
  }
}

// API (as it appears in code) -> [expression checked at runtime, removal statement]
const APIS = {
  "withResolvers": ["Promise.withResolvers", "delete Promise.withResolvers"],
  "Object.hasOwn": ["Object.hasOwn", "delete Object.hasOwn"],
  ".at(": ["[].at && ''.at && new Uint8Array(1).at", "delete Array.prototype.at; delete String.prototype.at; delete Object.getPrototypeOf(Uint8Array.prototype).at"],
  ".findLast(": ["[].findLast && new Uint8Array(1).findLast", "delete Array.prototype.findLast; delete Object.getPrototypeOf(Uint8Array.prototype).findLast"],
  ".findLastIndex(": ["[].findLastIndex", "delete Array.prototype.findLastIndex"],
  ".toSpliced(": ["[].toSpliced", "delete Array.prototype.toSpliced"],
  ".toSorted(": ["[].toSorted", "delete Array.prototype.toSorted"],
  ".toReversed(": ["[].toReversed", "delete Array.prototype.toReversed"],
  "transferToFixedLength": ["new ArrayBuffer(1).transferToFixedLength", "delete ArrayBuffer.prototype.transferToFixedLength"],
  "structuredClone(": ["globalThis.structuredClone", "globalThis.structuredClone = undefined"],
  "AbortSignal.any": ["AbortSignal.any", "delete AbortSignal.any"],
  "AbortSignal.timeout": ["AbortSignal.timeout", "delete AbortSignal.timeout"],
  "randomUUID": ["crypto.randomUUID", "Object.defineProperty(crypto, 'randomUUID', {value: undefined, configurable: true})"],
  "Object.groupBy": ["Object.groupBy", "delete Object.groupBy"],
  "Array.fromAsync": ["Array.fromAsync", "delete Array.fromAsync"],
};

// Which scripts run before each bundle in its realm.
const html = readFileSync(join(dist, "index.html"), "utf8");
const pageScripts = [...html.matchAll(/<script[^>]*src="\/assets\/([^"]+)"/g)].map((m) => m[1]);
const pagePolyfills = pageScripts.filter((s) => s.startsWith("polyfills"));
// src/legacy-polyfills.ts is bundled into the app entry (imported first by src/main.ts); load it standalone here.
const extraPolyfill = join(assets, "__legacy-polyfills.check.mjs");
const mainSrc = readFileSync(resolve("src/main.ts"), "utf8");
if (!/^import "\.\/legacy-polyfills";/m.test(mainSrc.split("\n").filter((l) => l.startsWith("import "))[0] ?? "")) {
  failed = true;
  console.error("✗ src/main.ts must import ./legacy-polyfills before anything else");
}
buildSync({ entryPoints: [resolve("src/legacy-polyfills.ts")], outfile: extraPolyfill, format: "esm", bundle: true, target: "safari15", logLevel: "error" });
const workers = files.filter((f) => /worker/i.test(f) && readFileSync(join(assets, f)).length > 1024);
const pageBundles = files.filter((f) => !workers.includes(f));

function check(label, bundles, loaders) {
  const src = bundles.map((b) => readFileSync(join(assets, b), "utf8")).join("\n");
  for (const [token, [expr, remove]] of Object.entries(APIS)) {
    if (!src.includes(token)) continue;
    const code = `${remove};\n${loaders.map((l) => `await import(${JSON.stringify(join(assets, l))});`).join("\n")}\nif (!(${expr})) { console.log("MISSING"); }`;
    let out = "";
    try {
      out = execFileSync(process.execPath, ["--input-type=module", "-e", code], { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] });
    } catch (e) {
      out = "MISSING " + (e.stderr || e.message).split("\n")[0];
    }
    if (out.includes("MISSING")) {
      failed = true;
      console.error(`✗ ${label}: uses ${token} but it is not polyfilled for Safari 15 (${out.trim()})`);
    } else {
      console.log(`✓ ${label}: ${token}`);
    }
  }
}

if (!pagePolyfills.length) {
  failed = true;
  console.error("✗ index.html loads no polyfill script before the app");
}
check("page", pageBundles, [...pagePolyfills, "__legacy-polyfills.check.mjs"]);
for (const w of workers) check(`worker ${w}`, [w], [w]);

rmSync(extraPolyfill, { force: true });

// 3) CSS: features Safari 15.0 lacks must be guarded
for (const f of readdirSync(assets).filter((n) => n.endsWith(".css"))) {
  const css = readFileSync(join(assets, f), "utf8");
  let rest = "";
  for (let i = 0; ; ) {
    const j = css.indexOf("@supports", i);
    if (j < 0) { rest += css.slice(i); break; }
    rest += css.slice(i, j);
    let k = css.indexOf("{", j) + 1;
    for (let d = 1; d; k++) d += css[k] === "{" ? 1 : css[k] === "}" ? -1 : 0;
    i = k;
  }
  const bad = [];
  if (/color-mix\(/.test(rest)) bad.push("color-mix() outside @supports (Safari 16.2)");
  if (/overflow-wrap:\s*anywhere/.test(rest)) bad.push("overflow-wrap:anywhere outside @supports (Safari 15.4)");
  if (/:has\(/.test(rest)) bad.push(":has() is not supported on Safari 15");
  for (const m of rest.matchAll(/([^{}]*):focus-visible([^{}]*)\{/g)) {
    if ((m[1] + m[2]).includes(",")) bad.push(`:focus-visible inside a selector list drops the whole rule on Safari < 15.4: ${(m[1] + ":focus-visible" + m[2]).trim().slice(0, 120)}`);
  }
  for (const m of rest.matchAll(/([a-z-]+):\s*[^;{}]*\b\d+(?:\.\d+)?[dls]vh\b/g)) {
    const before = rest.slice(Math.max(0, m.index - 200), m.index);
    if (!new RegExp(`${m[1]}:[^;{}]*\\dvh\\b`).test(before)) bad.push(`${m[0].slice(0, 60)} without a vh fallback (Safari 15.4)`);
  }
  for (const b of bad) { failed = true; console.error(`✗ ${f}: ${b}`); }
  if (!bad.length) console.log(`✓ ${f}: CSS guarded for Safari 15`);
}
if (failed) process.exit(1);
console.log("webcompat OK (Safari 15 / iOS 15)");
