<script lang="ts">
  // Telefon mit der App im Kleinen: läuft von selbst und lässt sich mit Finger, Maus und Pfeiltasten bedienen.
  // Die Karte zeigt Werne aus OpenStreetMap (lib/demo/city.ts), Teams und Punkte sind ausgedacht; nichts kommt vom Server.
  import { flushSync, onMount } from "svelte";
  import "$lib/demo/demo.css";
  import { OPEN_TEAM, RIVALS, S, START_POINTS, mapSvg, resetTiles, tiles, valueOf } from "$lib/demo/city";
  import { startDemo } from "$lib/demo/run";

  resetTiles();
  const lightMap = mapSvg(false);
  // Die dunkle Karte der Runde ist anfangs nicht zu sehen; sie entsteht erst im Browser und hält das HTML klein.
  let darkMap = $state("");
  const fmt = (n: number) => n.toLocaleString("de-DE");

  const own = tiles.filter((t) => t.team === "own" && (t.kind === "strong" || t.kind === "pale")).length;
  const contested = tiles.filter((t) => t.kind === "contested").length;
  const dist = (t: { x: number; y: number }) => Math.hypot(t.x - S.x, t.y - S.y);
  const near = tiles.filter((t) => t.kind === "potFull").sort((a, b) => dist(a) - dist(b))[0];
  const best = { name: near.name, sub: Math.max(50, Math.round((dist(near) * 3) / 10) * 10) + " m · voller Topf", val: valueOf(near) };

  const rows = [
    ...RIVALS.map((r) => ({ name: r.name, c: r.c, p: r.p, sub: r.m + " Mitglieder", me: false, open: false })),
    { name: "Zangenbande", c: "#7F77DD", p: START_POINTS, sub: "12 Mitglieder", me: true, open: false },
  ].sort((a, b) => b.p - a.p);
  rows.push({ name: OPEN_TEAM.name, c: OPEN_TEAM.c, p: OPEN_TEAM.p, sub: "außer Konkurrenz", me: false, open: true });

  let root = $state<HTMLElement>();
  onMount(() => {
    darkMap = mapSvg(true);
    flushSync();
    return startDemo(root!);
  });
</script>

<figure class="ad-demo" id="ad-demo" aria-labelledby="ad-demo-cap" bind:this={root}>
  <figcaption id="ad-demo-cap" class="sr-only">Vorschau der App am Beispiel der Altstadt von Werne mit ausgedachten Teams und Punkten: Eine Runde starten, zehn Minuten in einem Sechseck sammeln, bis es die Teamfarbe trägt, ein Sackfoto machen und die Punkte in der Rangliste sehen. Die Vorschau läuft von selbst und lässt sich mit Tastatur, Maus oder Finger bedienen.</figcaption>
  <div class="ad-phone">
    <div class="ad-screen-box">
      <div class="ad-screen" id="ad-screen">
        <div class="ad-status" aria-hidden="true">
          <span>10:24</span><span class="ad-island"></span>
          <span class="ad-icons">
            <svg width="18" height="12" viewBox="0 0 18 12" fill="currentColor"><rect x="0" y="8" width="3" height="4" rx="1"/><rect x="5" y="5.5" width="3" height="6.5" rx="1"/><rect x="10" y="3" width="3" height="9" rx="1"/><rect x="15" y="0" width="3" height="12" rx="1"/></svg>
            <svg width="16" height="12" viewBox="0 0 16 12" fill="currentColor"><path d="M8 2.2c2.3 0 4.4.9 6 2.4l1.2-1.3A10.4 10.4 0 0 0 8 .4C5.2.4 2.7 1.5.8 3.3L2 4.6a8.6 8.6 0 0 1 6-2.4zm0 3.6c1.4 0 2.7.5 3.6 1.4l1.3-1.3A7 7 0 0 0 8 4c-1.9 0-3.6.7-4.9 1.9l1.3 1.3c.9-.9 2.2-1.4 3.6-1.4zm0 3.5c-.6 0-1.1.2-1.5.6L8 11.5l1.5-1.6c-.4-.4-.9-.6-1.5-.6z"/></svg>
            <svg width="26" height="12" viewBox="0 0 26 12" fill="none"><rect x=".5" y=".5" width="22" height="11" rx="3.5" stroke="currentColor" opacity=".4"/><rect x="2" y="2" width="17" height="8" rx="2" fill="currentColor"/><rect x="24" y="4" width="1.6" height="4" rx=".8" fill="currentColor" opacity=".4"/></svg>
          </span>
        </div>

        <!-- Start -->
        <section class="ad-scr ad-scr-home on" data-scene="home" aria-label="Startbildschirm">
          <div class="ad-home-body">
            <div class="ad-hcard">
              <div class="ad-hc-top"><span>Beispiel-Challenge Werne · noch 12 Tage</span>
                <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 3v12M7 8l5-5 5 5M5 13v7h14v-7"/></svg></div>
              <div class="ad-hc-team"><span class="ad-hx" style="width:20px;height:23px;background:#AFA9EC"></span>Zangenbande<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="#CECBF6" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M9 5l7 7-7 7"/></svg></div>
              <div class="ad-hc-place" id="ad-place">Platz 2 von 5 in Werne · 18 % gesäubert</div>
              <div class="ad-hc-big" id="ad-big">1.240 Punkte</div>
              <div class="ad-hc-cap" id="ad-cap">noch 28 Punkte bis Platz 1 · Grüne Füchse</div>
              <div class="ad-hc-bar"><span id="ad-bar" style="width:97.8%"></span></div>
              <div class="ad-hc-foot"><span id="ad-ours">Ihr: 1.240</span><span id="ad-first">Platz 1: 1.268</span></div>
            </div>
            <div class="ad-sec-h"><h3>Euer Revier</h3><span id="ad-count">{own} Kacheln · {contested} umkämpft</span></div>
            <div class="ad-minimap" id="ad-minimap" aria-hidden="true">{@html lightMap}</div>
            <div class="ad-legend" aria-hidden="true">
              <div><span><i class="ad-hx" style="background:#7F77DD"></i>ihr</span><span><i class="ad-hx" style="background:#1D9E75"></i>Grüne Füchse</span><span><i class="ad-hx" style="background:#D4537E"></i>Krümelkommando</span><span><i class="ad-hx" style="background:#D85A30"></i>Sack &amp; Pack</span></div>
              <div><span><i class="ad-hx ad-stripes"></i>umkämpft</span><span><i class="ad-hx" style="background:#CECBF6"></i>verblasst</span><span><i class="ad-hx" style="background:#F2C77F"></i>voller Topf</span><span><i class="ad-hx" style="background:#D9D6CC"></i>offen</span></div>
            </div>
            <h3 class="ad-sec-t">Lohnt sich in deiner Nähe</h3>
            <div class="ad-move"><span class="ad-hx" style="background:#F2C77F"></span><span><b id="ad-mv-name">{best.name}</b><small id="ad-mv-sub">{best.sub}</small></span><span class="ad-val" id="ad-mv-val">+{best.val}</span></div>
          </div>
        </section>

        <!-- Runde -->
        <section class="ad-scr ad-scr-round" data-scene="round" aria-label="Runde" inert>
          <!-- Die Karte ist eine eigene Bedienfläche (role="application"): Pfeiltasten bewegen den Punkt, run.ts hängt die Tasten an. -->
          <!-- svelte-ignore a11y_no_noninteractive_tabindex -->
          <div class="ad-rmap" id="ad-rmap" tabindex="0" role="application" aria-label="Karte der Runde. Pfeiltasten gehen von Sechseck zu Sechseck, Tippen oder Ziehen führt den Punkt.">{@html darkMap}</div>
          <div class="ad-rtop"><div class="ad-rt-1"><span><i class="ad-live"></i>Runde läuft</span><span id="ad-total">Sammelzeit 0:00</span></div><div class="ad-rt-name" id="ad-tname">–</div></div>
          <div class="ad-toast" id="ad-toast" aria-hidden="true">Kachel gewertet · +35</div>
          <div class="ad-rpanel">
            <div class="ad-rp-row">
              <div class="ad-ring" aria-hidden="true">
                <svg width="104" height="104" viewBox="0 0 104 104"><circle cx="52" cy="52" r="44" fill="none" stroke="#2E2B4D" stroke-width="10"/><circle id="ad-ring" cx="52" cy="52" r="44" fill="none" stroke="#7F77DD" stroke-width="10" stroke-linecap="round" stroke-dasharray="276.5" stroke-dashoffset="276.5" transform="rotate(-90 52 52)"/></svg>
                <span class="ad-hx" id="ad-rhex"></span>
              </div>
              <div><div class="ad-rbig" id="ad-rbig">0:00</div><div class="ad-rsmall" id="ad-rsmall">von 10:00 in dieser Kachel</div></div>
            </div>
            <div class="ad-rhint" id="ad-rhint">Bleib in diesem Sechseck</div>
            <div class="ad-rsub">Das helle Sechseck ist deine Kachel, es füllt sich in eurer Farbe.</div>
            <div class="ad-safety" id="ad-safety" hidden>Feste Handschuhe, möglichst eine Greifzange. Spritzen nie anfassen, sondern dem Mängelmelder melden. Nur auf Gehwegen, Plätzen und Grünflächen, nie auf der Fahrbahn.</div>
            <div class="ad-rbtns"><button class="ad-b-out" id="ad-safe" aria-expanded="false">Sicherheit</button><button class="ad-b-light" id="ad-end">Runde beenden</button></div>
          </div>
        </section>

        <!-- Sackfoto -->
        <section class="ad-scr ad-scr-photo" data-scene="photo" aria-label="Sackfoto" inert>
          <h4>Sackfoto</h4>
          <p class="ad-p-text">Nur das Gesammelte fotografieren, keine Personen, Kennzeichen oder Hauseingänge.</p>
          <div class="ad-frame" id="ad-frame">
            <div class="ad-dash"></div><div class="ad-frame-t" style="font-size:14px;color:#CECBF6">Beutel in den Rahmen</div>
            <div class="ad-bag">
              <svg width="150" height="170" viewBox="0 0 150 170" aria-hidden="true">
                <ellipse cx="75" cy="158" rx="52" ry="7" fill="#1A1830"/>
                <path d="M38 52c-14 30-18 72-6 92 10 14 76 14 86 0 12-20 8-62-6-92-20-8-54-8-74 0z" fill="#3C3489"/>
                <path d="M50 62c-8 26-9 58-2 76" stroke="#534AB7" stroke-width="7" stroke-linecap="round" fill="none"/>
                <path d="M96 60c6 18 9 40 6 62" stroke="#2D2770" stroke-width="5" stroke-linecap="round" fill="none"/>
                <path d="M58 52c4-10 30-10 34 0" fill="#3C3489"/>
                <path d="M63 48c-6-12-18-16-24-12 8 0 14 6 16 14zM87 48c6-12 18-16 24-12-8 0-14 6-16 14z" fill="#534AB7"/>
                <ellipse cx="75" cy="47" rx="10" ry="6" fill="#7F77DD"/>
              </svg>
              <div style="font-size:14px;color:#CECBF6">Foto aufgenommen</div>
            </div>
            <div class="ad-flash" id="ad-flash"></div>
          </div>
          <button class="ad-shutter" id="ad-shutter" aria-label="Foto aufnehmen"><span></span></button>
          <p class="ad-p-note">Ohne Foto zählt die Runde nicht.</p>
          <div class="ad-amount">
            <h5>Wie viel ist es?</h5>
            <div class="ad-chips" id="ad-chips">
              <button class="ad-chip" data-v="0.5" aria-pressed="false">halber Sack</button>
              <button class="ad-chip" data-v="1" aria-pressed="false">1</button>
              <button class="ad-chip" data-v="2" aria-pressed="false">2</button>
              <button class="ad-chip" data-v="3" aria-pressed="false">3 oder mehr</button>
            </div>
            <p class="ad-a-note">Die Menge zählt nicht für die Punkte, nur für die Säcke.</p>
            <p class="ad-p-hint" id="ad-phint"></p>
            <button class="ad-b-light" id="ad-next">Weiter</button>
          </div>
        </section>

        <!-- Wohin -->
        <section class="ad-scr ad-scr-where" data-scene="where" aria-label="Wohin kommt der Sack?" inert>
          <button class="ad-back" id="ad-back" aria-label="Zurück zum Foto"><svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 5l-7 7 7 7"/></svg></button>
          <h4>Wohin kommt der Sack?</h4>
          <p class="ad-w-text">Säcke nie im öffentlichen Raum abstellen, auch nicht kurz neben Papierkörben oder an der Haltestelle.</p>
          <div class="ad-opts" role="radiogroup" aria-label="Wohin kommt der Sack?">
            <button class="ad-opt" role="radio" aria-checked="false" data-v="tonne"><span class="ad-radio"><i></i></span><span><b>Nehme ich mit in meine Restmülltonne</b><small>bis zu einem vollen Sack</small></span></button>
            <button class="ad-opt" role="radio" aria-checked="false" data-v="abhol"><span class="ad-radio"><i></i></span><span><b>Zum Abholort meiner angemeldeten Aktion</b><small>mehr als ein Sack nur als angemeldete Aktion</small></span></button>
          </div>
          <p class="ad-w-hint" id="ad-whint"></p>
          <button class="ad-b-violet" id="ad-finish">Runde abschließen</button>
        </section>

        <!-- Ergebnis -->
        <section class="ad-scr ad-scr-result" data-scene="result" aria-label="Ergebnis" inert>
          <div class="ad-r-some">
            <span class="ad-hx ad-r-hex"></span>
            <div class="ad-r-big" id="ad-gain">+0</div>
            <div class="ad-r-for">Punkte für Zangenbande</div>
            <div class="ad-r-line" id="ad-rline"></div>
            <div class="ad-r-box"><div><span>Grundwert<small id="ad-base-x"></small></span><span id="ad-base"></span></div><div><span>Topf<small id="ad-pot-x"></small></span><span id="ad-pot"></span></div></div>
            <div class="ad-r-gap"><div class="ad-l"><span>Abstand zu Platz 1</span><b id="ad-gap"></b></div><div class="ad-bar2"><span id="ad-gapbar"></span></div><div class="ad-msg" id="ad-gapmsg"></div></div>
          </div>
          <div class="ad-r-none">
            <span class="ad-hx" style="width:84px;height:97px;background:#534AB7;margin:40px auto 0;display:block"></span>
            <div style="font-size:24px;font-weight:600;margin-top:20px">Noch nicht gewertet</div>
            <div style="font-size:15px;color:#CECBF6;margin-top:10px;line-height:1.5" id="ad-none"></div>
          </div>
          <button class="ad-b-light" id="ad-home">Zurück zum Start</button>
        </section>

        <!-- Ranglisten -->
        <section class="ad-scr ad-scr-rank" data-scene="ranking" aria-label="Ranglisten" inert>
          <h4>Ranglisten</h4>
          <div class="ad-rk-sub">Beispiel-Challenge Werne · Tag 9 von 21</div>
          <div class="ad-seg" aria-hidden="true"><span>Teams</span><span>Personen</span></div>
          <div class="ad-rk-list"><div class="ad-rk-rows" role="list">
            {#each rows as r, i (r.name)}
              <div class="ad-rk-row" class:me={r.me} role="listitem" data-n={r.name} style="transform: translateY({i * 56}px)"><span class="ad-n">{r.open ? "–" : i + 1}</span><span class="ad-hx" style="background:{r.c}"></span><span class="ad-nm"><b>{r.name}</b><small>{r.sub}</small></span><span class="ad-pt">{fmt(r.p)}</span></div>
            {/each}
          </div></div>
          <p class="ad-rk-note">Endgültig sieben Tage nach dem Ende, die ersten drei Plätze werden vorher geprüft.</p>
        </section>

        <nav class="ad-tabs" id="ad-tabs" aria-label="App-Navigation">
          <button class="ad-tab cur" id="ad-tab-home"><svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M3 11l9-8 9 8"/><path d="M5 10v10h14V10"/></svg>Start</button>
          <span class="ad-tab" aria-hidden="true"><svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="9" cy="8" r="3.5"/><path d="M2.5 20c0-3.6 2.9-6 6.5-6s6.5 2.4 6.5 6"/><path d="M16 4.5a3.5 3.5 0 010 7"/><path d="M18 14.2c2.2.7 3.5 2.8 3.5 5.8"/></svg>Team</span>
          <button class="ad-tab ad-tab-run" id="ad-tab-run" aria-label="Runde starten"><span class="ad-disc"><svg width="24" height="24" viewBox="0 0 24 24" fill="#FFFFFF" aria-hidden="true"><path d="M8 5v14l11-7z"/></svg></span>Runde</button>
          <button class="ad-tab" id="ad-tab-rank"><svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M8 4h8v5a4 4 0 01-8 0z"/><path d="M8 6H5a3 3 0 003 4"/><path d="M16 6h3a3 3 0 01-3 4"/><path d="M12 13v4"/><path d="M8 20h8"/></svg>Ranglisten</button>
          <span class="ad-tab" aria-hidden="true"><svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="8" r="4"/><path d="M4 21c0-4 3.6-7 8-7s8 3 8 7"/></svg>Ich</span>
        </nav>
      </div>
    </div>
  </div>

  <div class="ad-demo-side">
    <ol class="ad-steps" id="ad-steps" aria-label="Eine Runde in vier Schritten">
      <li><button data-step="1" aria-current="step"><span class="ad-num">1</span><b>Runde starten</b><small>Die Karte zeigt, wo lange niemand war. Gelb heißt: voller Topf.</small></button></li>
      <li><button data-step="2"><span class="ad-num">2</span><b>Zehn Minuten im Sechseck</b><small>Der Ring zählt die Sammelzeit, die Kachel füllt sich in der Teamfarbe.</small></button></li>
      <li><button data-step="3"><span class="ad-num">3</span><b>Sackfoto</b><small>Ohne Foto zählt die Runde nicht. Der Sack kommt in die eigene Tonne.</small></button></li>
      <li><button data-step="4"><span class="ad-num">4</span><b>Punkte fürs Team</b><small>Grundwert plus Topf. Die Rangliste zeigt, wer vorne liegt.</small></button></li>
    </ol>
    <p class="ad-step-cap" id="ad-stepcap" aria-hidden="true">Die Karte zeigt, wo lange niemand war. Gelb heißt: voller Topf.</p>
    <div class="ad-demo-ctl">
      <button class="ad-play" id="ad-play" type="button"><svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path id="ad-play-icon" d="M7 5h3.5v14H7zM13.5 5H17v14h-3.5z"/></svg><span id="ad-play-t">Pause</span></button>
      <p>Probieren Sie es aus: Sechseck antippen, Punkt ziehen oder Pfeiltasten. Im Zeitraffer, zehn Minuten dauern hier vier Sekunden.</p>
    </div>
    <p class="ad-credit">Karte: Altstadt von Werne, © <a href="https://www.openstreetmap.org/copyright">OpenStreetMap-Mitwirkende</a>. Teams und Punkte sind ausgedacht.</p>
  </div>
  <p class="sr-only" aria-live="polite" id="ad-say"></p>
</figure>
