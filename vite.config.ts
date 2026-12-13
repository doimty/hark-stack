import { defineConfig } from "vite";
import legacy from "@vitejs/plugin-legacy";

const host = process.env.TAURI_DEV_HOST;

// Oldest engines we ship to. iOS 15 WKWebView (Safari 15.0) is the floor; Android WebView follows Chrome.
// Syntax is lowered by esbuild, and missing runtime APIs are polyfilled from core-js based on actual usage.
const TARGETS = ["safari >= 15", "ios_saf >= 15", "chrome >= 105"];

export default defineConfig({
  clearScreen: false,
  plugins: [
    legacy({
      // No separate legacy (SystemJS) bundle: every target supports ES modules.
      renderLegacyChunks: false,
      modernTargets: TARGETS,
      modernPolyfills: true,
      // The generated chunks themselves reference this API (Safari 15.4+).
      additionalModernPolyfills: ["core-js/modules/es.object.has-own.js"],
    }),
  ],
  build: {
    target: ["safari15"],
    cssTarget: ["safari15", "chrome105"],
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
