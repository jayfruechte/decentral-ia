import { defineConfig } from "vite";
import { fileURLToPath } from "node:url";
const page = (p) => fileURLToPath(new URL(p, import.meta.url));
export default defineConfig({
  base: "/decentral-ia/",
  worker: { format: "es" },
  build: { target: "es2022", rollupOptions: { input: { home: page("index.html"), maps: page("maps/index.html") } } },
});
