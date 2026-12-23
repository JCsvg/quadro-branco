import { build } from "esbuild";
import { cp } from "node:fs/promises";
await cp("public", "dist", { recursive: true });
await build({
  entryPoints: ["app.js"],
  bundle: true,
  outfile: "dist/app.js",
  minify: true,
  legalComments: "eof",
});
