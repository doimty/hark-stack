import { defineConfig, type Plugin } from "vite";
import legacy from "@vitejs/plugin-legacy";
import { transformAsync } from "@babel/core";

const host = process.env.TAURI_DEV_HOST;

// Oldest engines we ship to. iOS 15 WKWebView (Safari 15.0) is the floor; Android WebView follows Chrome.
// Syntax is lowered by esbuild, and missing runtime APIs are polyfilled from core-js based on actual usage.
const TARGETS = ["safari >= 15", "ios_saf >= 15", "chrome >= 105"];
const CORE_JS = "3.51";

/**
 * Module workers (pdf.js worker) are not covered by @vitejs/plugin-legacy, so inject core-js
 * imports for whatever APIs each worker module uses, the same way the main bundle gets them.
 */
function workerCoreJs(): Plugin {
  return {
    name: "worker-core-js-usage",
    enforce: "post",
    async transform(code, id) {
      if (!/\.(m?js|ts)$/.test(id.split("?")[0]) || id.includes("/node_modules/core-js/")) return null;
      const result = await transformAsync(code, {
        filename: id,
        babelrc: false,
        configFile: false,
        compact: false,
        sourceType: "module",
        presets: [
          [
            "@babel/preset-env",
            {
              targets: TARGETS,
              modules: false,
              bugfixes: true,
              useBuiltIns: "usage",
              corejs: CORE_JS,
              // syntax is esbuild's job; only add polyfill imports
              exclude: [/^transform-/, /^bugfix\//],
            },
          ],
        ],
      });
      return result?.code ? { code: result.code, map: result.map } : null;
    },
  };
}

export default defineConfig({
  clearScreen: false,
  plugins: [
    legacy({
      // No separate legacy (SystemJS) bundle: every target supports ES modules.
      renderLegacyChunks: false,
      modernTargets: TARGETS,
      modernPolyfills: true,
    }),
  ],
  build: {
    cssTarget: ["safari15", "chrome105"],
  },
  worker: {
    format: "es",
    plugins: () => [workerCoreJs()],
  },
  server: {
    port: 1420,
    strictPort: true,
    host: host || false,
    hmr: host
      ? {
          protocol: "ws",
          host,
          port: 1421,
        }
      : undefined,
    watch: {
      ignored: ["**/src-tauri/**"],
    },
  },
});
