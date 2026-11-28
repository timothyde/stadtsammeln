<script lang="ts">
  type U = { id: string; email: string | null; isAdmin: boolean; aal2: boolean } | null;
  let { user, path }: { user: U; path: string } = $props();
  const landing = $derived(path === "/");
  const initial = $derived((user?.email ?? "?").slice(0, 1).toUpperCase());
  const cur = (prefix: string) => (path === prefix || path.startsWith(prefix + "/") ? "page" : undefined);
</script>

<header class="top">
  <div class="wrap bar" class:wide={!landing} class:landing>
    <a class="brand" href="/"
      ><svg class="logo" viewBox="0 0 24 30" aria-hidden="true" focusable="false"
        ><path class="bag" d="M12 30 0 23.1V10.9l8.7-5c.8-.5 1.3-.9 1.5-1.4L5.6 1.2C8.2-.1 10.6 1.2 12 3.2c1.4-2 3.8-3.3 6.4-2L13.8 4.5c.2.5.7.9 1.5 1.4l8.7 5v12.2Z" /><path
          class="folds"
          d="M10.6 6.8C10 8.6 8.9 10 7.3 11.2M12 7.2v4.6M13.4 6.8c.6 1.8 1.7 3.2 3.3 4.4"
        /></svg
      >Stadtsammeln</a
    >
    <nav aria-label="Hauptmenü">
      {#if landing}
        <a href="#nutzen">Für Kommunen</a>
        <a href="#ablauf">Ablauf</a>
        <a href="#challenges">Challenges</a>
        <a href="#fragen">Fragen</a>
        <a href="#datenschutz">Datenschutz</a>
      {:else if user?.isAdmin}
        <a href="/admin/anfragen" aria-current={cur("/admin/anfragen")}>Anfragen prüfen</a>
        <a href="/admin/challenges" aria-current={cur("/admin/challenges")}>Alle Challenges</a>
        <a href="/meine" aria-current={cur("/meine")}>Meine Challenges</a>
      {:else if user}
        <a href="/meine" aria-current={cur("/meine")}>Meine Challenges</a>
        <a href="/anfragen" aria-current={cur("/anfragen")}>Challenge anfragen</a>
      {:else}
        <a href="/">Zur Startseite</a>
      {/if}
    </nav>
    <div class="actions">
      {#if user}
        {#if user.isAdmin && user.aal2}
          <span class="admin"><svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 3l7 3v5c0 4.5-3 8.5-7 10-4-1.5-7-5.5-7-10V6z"/><path d="M9 12l2 2 4-4"/></svg>Super-Admin · zweiter Faktor aktiv</span>
        {/if}
        <a class="plain" href="/konto" aria-current={cur("/konto")}>Konto</a>
        <form method="post" action="/abmelden"><button class="plain" type="submit">Abmelden</button></form>
        <a class="avatar" href="/konto" aria-label="Angemeldet als {user.email}">{initial}</a>
      {:else}
        <a class="plain signin" href="/anmelden">Anmelden</a>
        {#if landing}<a class="btn light" href="/anfragen">Challenge anfragen</a>{/if}
      {/if}
    </div>
  </div>
</header>

<style>
  .top { background: var(--night); color: #fff; }
  .bar { display: flex; flex-wrap: wrap; align-items: center; gap: 12px 28px; padding-top: 14px; padding-bottom: 14px; }
  .brand { display: flex; align-items: center; gap: 10px; color: #fff; text-decoration: none; font-family: var(--display); font-weight: 600; font-size: 20px; }
  /* Logo: die Kachel als zugebundener Müllsack (dasselbe Bild wie favicon.svg und das App-Icon). */
  .logo { width: 24px; height: 30px; flex: none; }
  .logo .bag { fill: var(--violet-2); }
  .logo .folds { fill: none; stroke: var(--violet-4); stroke-width: 1.2; stroke-linecap: round; opacity: 0.6; }
  nav { display: flex; flex-wrap: wrap; gap: 4px 22px; flex: 1 1 auto; font-size: 15px; }
  nav a { color: var(--violet-4); text-decoration: none; padding: 10px 0; border-bottom: 2px solid transparent; }
  nav a:hover { color: #fff; }
  nav a[aria-current="page"] { color: #fff; font-weight: 600; border-bottom-color: var(--violet-2); }
  .actions { display: flex; gap: 6px 10px; align-items: center; flex-wrap: wrap; }
  .actions form { margin: 0; }
  .admin { display: inline-flex; gap: 6px; align-items: center; font-size: 13px; color: var(--violet-4); margin-right: 6px; }
  .plain { color: #fff; text-decoration: none; font-size: 15px; font-weight: 500; padding: 10px 8px; background: none; border: 0; font-family: inherit; cursor: pointer; }
  .plain:hover { color: var(--violet-4); }
  /* Landingpage auf dem Handy: Sprungmarken weg, damit „Challenge anfragen“ in eine Zeile passt. */
  @media (max-width: 900px) { .landing nav { display: none; } .landing .actions { margin-left: auto; } }
  @media (max-width: 420px) {
    .landing .signin { display: none; }
    .landing.bar { column-gap: 10px; }
    .landing .brand { font-size: 17px; gap: 8px; }
    .landing .actions .btn { font-size: 14px; padding: 8px 10px; }
  }
  .avatar { width: 36px; height: 36px; border-radius: 50%; background: var(--violet); color: #fff; display: grid; place-items: center; font-size: 14px; font-weight: 600; text-decoration: none; }
</style>
