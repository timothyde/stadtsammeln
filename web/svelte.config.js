import adapter from "@sveltejs/adapter-node";

/** @type {import('@sveltejs/kit').Config} */
export default {
  kit: {
    adapter: adapter({ out: "build" }),
    // Nichts von Dritten: Schriften, Grundkarte und Skripte kommen vom eigenen Server, Supabase
    // spricht nur der Server an. Die Karte braucht Worker aus blob: und Bilder aus data:/blob:.
    csp: {
      mode: "auto",
      directives: {
        "default-src": ["self"],
        "script-src": ["self"],
        "style-src": ["self", "unsafe-inline"],
        "img-src": ["self", "data:", "blob:"],
        "font-src": ["self"],
        "connect-src": ["self"],
        "worker-src": ["self", "blob:"],
        "child-src": ["blob:"],
        "frame-ancestors": ["none"],
        "form-action": ["self"],
        "base-uri": ["self"],
        "object-src": ["none"],
      },
    },
  },
};
