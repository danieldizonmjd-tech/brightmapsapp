import * as esbuild from "esbuild";

const watch = process.argv.includes("--watch");

/** @type {import('esbuild').BuildOptions} */
const appOptions = {
  entryPoints: ["frontend/js/flow/app.js"],
  bundle: true,
  format: "esm",
  outfile: "frontend/dist/app.bundle.js",
  sourcemap: true,
  minify: !watch,
  target: ["es2020"],
  logLevel: "info",
};

/** Copy controls.js (non-module) as-is, just minify */
const controlsOptions = {
  entryPoints: ["frontend/js/flow/controls.js"],
  bundle: false,
  outfile: "frontend/dist/controls.bundle.js",
  sourcemap: true,
  minify: !watch,
  target: ["es2020"],
  logLevel: "info",
};

if (watch) {
  const ctxApp = await esbuild.context(appOptions);
  const ctxCtrl = await esbuild.context(controlsOptions);
  await ctxApp.watch();
  await ctxCtrl.watch();
  console.log("Watching for changes...");
} else {
  await esbuild.build(appOptions);
  await esbuild.build(controlsOptions);
}
