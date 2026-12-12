// pdf.js worker entry: install iOS 15/16 polyfills before pdf.js evaluates.
import "./legacy-polyfills";
import "pdfjs-dist/legacy/build/pdf.worker.mjs";
