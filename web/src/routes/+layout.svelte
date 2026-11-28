<script lang="ts">
  import "@fontsource/inter/400.css";
  import "@fontsource/inter/500.css";
  import "@fontsource/inter/600.css";
  import "@fontsource/space-grotesk/500.css";
  import "@fontsource/space-grotesk/600.css";
  import "../app.css";
  import { page } from "$app/state";
  import Header from "$lib/components/Header.svelte";
  import Footer from "$lib/components/Footer.svelte";

  let { data, children } = $props();
</script>

<a class="skip sr-only" href="#inhalt">Zum Inhalt</a>
<Header user={data.user} path={page.url.pathname} />
<main id="inhalt">
  {@render children()}
</main>
<Footer />

<style>
  .skip:focus { position: fixed; left: 12px; top: 12px; width: auto; height: auto; clip: auto; z-index: 10; background: #fff; padding: 8px 12px; border-radius: 8px; }
</style>
