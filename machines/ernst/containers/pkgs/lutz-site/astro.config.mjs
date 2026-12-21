// @ts-check
import { defineConfig } from "astro/config";

export default defineConfig({
  site: "https://lutz.goclan.org",
  // German at /, English at /en/.
  i18n: {
    defaultLocale: "de",
    locales: ["de", "en"],
    routing: { prefixDefaultLocale: false },
  },
  // Every page is a directory with an index.html, which is what nginx serves.
  trailingSlash: "always",
  build: { format: "directory" },
  // No telemetry, no dev toolbar in the built site.
  devToolbar: { enabled: false },
  // Emit every asset as a file, never a data: URI: the CSP nginx sends
  // (containers/traefik.nix) allows fonts and images from 'self' only.
  vite: { build: { assetsInlineLimit: 0 } },
});
