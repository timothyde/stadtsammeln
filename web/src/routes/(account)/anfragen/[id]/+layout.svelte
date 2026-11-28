<script lang="ts">
  import { page } from "$app/state";
  import { STEPS } from "$lib/steps";

  let { data, children } = $props();
  const current = $derived(page.url.pathname.split("/").at(-1));
  const index = $derived(STEPS.findIndex((s) => s.key === current));
</script>

<section class="wrap page stack-lg">
  {#if current !== "fertig"}
    <div class="stack" style="gap: 10px">
      <a class="small" href="/anfragen">← Challenge anfragen</a>
      <h1 style="font-size: clamp(28px, 4vw, 38px)">{data.request.name ?? "Neue Anfrage"}</h1>
      <nav aria-label="Schritte">
        <ol class="steps">
          {#each STEPS as s, i}
            <li class:done={i < index} class:now={i === index}>
              <a href="/anfragen/{data.request.id}/{s.key}" aria-current={i === index ? "step" : undefined}><span class="n">{i + 1}</span>{s.label}</a>
            </li>
          {/each}
        </ol>
      </nav>
    </div>
  {/if}
  {@render children()}
</section>

<style>
  .steps { list-style: none; margin: 0; padding: 0; display: grid; gap: 8px; grid-template-columns: repeat(auto-fit, minmax(min(100%, 180px), 1fr)); }
  .steps a { display: flex; gap: 10px; align-items: center; padding: 10px 12px; border-radius: 14px; border: 1.5px solid var(--line-2); background: #fff; color: var(--ink); text-decoration: none; font-weight: 600; font-size: 14px; }
  .steps .n { width: 24px; height: 26px; display: inline-flex; align-items: center; justify-content: center; font-size: 13px; background: var(--soft); clip-path: polygon(50% 0, 100% 25%, 100% 75%, 50% 100%, 0 75%, 0 25%); flex: none; }
  .steps .now a { border-color: var(--violet); background: var(--violet-5); }
  .steps .now .n { background: var(--violet); color: #fff; }
  .steps .done .n { background: var(--violet-4); }
</style>
