import { build } from "esbuild";
import { cp } from "node:fs/promises";
await cp("public", "dist", { recursive: true });
await build({
  entryPoints: ["public/style.css"],
  bundle: true,
  outfile: "dist/style.css",
  loader: { ".woff2": "dataurl" },
});
await build({
  entryPoints: ["app.js"],
  bundle: true,
  outfile: "dist/app.js",
  minify: true,
  legalComments: "eof",
});
