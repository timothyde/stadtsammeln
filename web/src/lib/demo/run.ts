// Ablauf des Telefon-Mockups: Selbstlauf als kleine Regie, Eingaben per Tippen, Ziehen und Pfeiltasten.
// Alles läuft im Browser mit ausgedachten Teams und Punkten, nichts geht an den Server.

import {
  A, B, CAM, COLS, OPEN_TEAM, R, RIVALS, ROWS, S, START_POINTS, W,
  fillOf, hexAt, hexPoints, labelsSvg, resetTiles, tileAt, tiles, valueOf, type Tile,
} from "./city";

const SPEED = 150;            // Zeitraffer: zehn Minuten in vier Sekunden
const NEED = 600;             // Mindestzeit der Vorlage „Kommune“, hier nur zum Anzeigen
const { k: CAM_K, x: DOT_X, y: DOT_Y } = CAM;
const ROUTE = [A, B];
const RING = 276.5;

type Scene = "home" | "round" | "photo" | "where" | "result" | "ranking";
type Scored = { t: Tile; pot: number; factor: number; val: number };

const fmt = (n: number) => Math.round(n).toLocaleString("de-DE");
const clock = (s: number) => {
  s = Math.floor(s);
  const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), x = String(s % 60).padStart(2, "0");
  return h ? h + ":" + String(m).padStart(2, "0") + ":" + x : m + ":" + x;
};

export function startDemo(root: HTMLElement): () => void {
  const reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const $ = <T extends Element = HTMLElement>(id: string) => root.querySelector("#" + id) as T;
  const $$ = <T extends Element = HTMLElement>(sel: string) => [...root.querySelectorAll<T & Element>(sel)] as T[];

  if (reduced) for (const a of $$("animateTransform")) a.remove();
  const lightPolys = $$<SVGPolygonElement>("#ad-minimap .ad-tiles polygon");
  const darkPolys = $$<SVGPolygonElement>("#ad-rmap .ad-tiles polygon");
  const lightCont = $$<SVGPolygonElement>("#ad-minimap .ad-cont polygon");
  const darkCont = $$<SVGPolygonElement>("#ad-rmap .ad-cont polygon");
  const cam = $<SVGGElement>("dm-cam"), dotEl = $<SVGGElement>("dm-dot"), curEl = $<SVGPolygonElement>("dm-cur");
  const clipEl = $<SVGPolygonElement>("dm-clipp"), fillEl = $<SVGRectElement>("dm-fill");
  const lightLbls = $<SVGGElement>("lm-lbls"), darkLbls = $<SVGGElement>("dm-lbls");
  const scenes = $$(".ad-scr");
  const screen = $("ad-screen"), tabs = $("ad-tabs"), toast = $("ad-toast"), ring = $<SVGCircleElement>("ad-ring");
  const photoScr = root.querySelector(".ad-scr-photo") as HTMLElement, frame = $("ad-frame");

  const st = {
    scene: "home" as Scene, t: 0, done: new Set<string>(), after: false,
    auto: !reduced, paused: reduced, idle: 0,
    points: START_POINTS, before: START_POINTS,
    today: new Set<number>(), secs: {} as Record<number, number>, scored: [] as Scored[], fresh: null as Tile | null, total: 0,
    dot: { x: S.x, y: S.y }, cam: { x: S.x, y: S.y }, target: null as { x: number; y: number } | null,
    drag: false, userMove: false, moved: false,
    cur: undefined as Tile | null | undefined, hold: 0, endAt: 0, upLeft: true,
    amount: null as string | null, where: null as string | null, gain: 0,
  };

  const once = (key: string, fn: () => void) => { if (!st.done.has(key)) { st.done.add(key); fn(); } };
  const say = (msg: string) => { if (!st.auto) $("ad-say").textContent = msg; };
  const setText = (id: string, v: string) => { const el = $(id); if (el.textContent !== v) el.textContent = v; };
  const coin = (id: string, on: boolean) => $(id).classList.toggle("pts", on);
  const press = (id: string) => { const el = $(id); el.classList.remove("ad-press"); void el.offsetWidth; el.classList.add("ad-press"); };

  function paint(t: Tile, flip: boolean) {
    for (const [polys, cont] of [[lightPolys, lightCont], [darkPolys, darkCont]]) {
      polys[t.i].setAttribute("fill", fillOf(t));
      if (t.kind === "contested") cont[t.i].removeAttribute("display"); else cont[t.i].setAttribute("display", "none");
    }
    if (flip && !reduced) {
      const p = darkPolys[t.i];
      p.classList.remove("ad-flip"); void p.getBBox(); p.classList.add("ad-flip");
    }
  }

  // Punkte in den Sechsecken: Startkarte nur die wertvollsten, Runde alle außer der Kachel unter dem Punkt.
  function labels(light = true) {
    if (light) lightLbls.innerHTML = labelsSvg(false, st.today, null);
    darkLbls.innerHTML = labelsSvg(true, st.today, st.cur ?? null);
  }

  function standing(points: number) {
    const rank = 1 + RIVALS.filter((r) => r.p > points).length;
    const first = RIVALS.reduce((a, b) => (b.p > a.p ? b : a));
    return { rank, first, gap: rank === 1 ? 0 : first.p - points };
  }

  function go(scene: Scene) {
    st.scene = scene; st.t = 0; st.done.clear();
    for (const s of scenes) { const on = s.dataset.scene === scene; s.classList.toggle("on", on); s.inert = !on; }
    screen.classList.toggle("dark", scene === "round" || scene === "photo" || scene === "result");
    const withTabs = scene === "home" || scene === "ranking";
    tabs.classList.toggle("off", !withTabs); tabs.inert = !withTabs;
    $("ad-tab-home").classList.toggle("cur", scene === "home");
    $("ad-tab-rank").classList.toggle("cur", scene === "ranking");
    const step = scene === "home" ? (st.after ? 4 : 1) : scene === "round" ? 2 : scene === "photo" || scene === "where" ? 3 : 4;
    for (const b of $$("[data-step]")) {
      if (+b.dataset.step! === step) { b.setAttribute("aria-current", "step"); setText("ad-stepcap", b.querySelector("small")!.textContent ?? ""); }
      else b.removeAttribute("aria-current");
    }
    if (scene === "home") renderHome();
    if (scene === "ranking") renderRanking(st.before, false);
    const names: Record<Scene, string> = { home: "Startbildschirm", round: "Runde läuft", photo: "Sackfoto", where: "Wohin kommt der Sack?", result: "Ergebnis", ranking: "Ranglisten" };
    say(names[scene]);
  }

  function renderHome() {
    const s = standing(st.points);
    setText("ad-place", "Platz " + s.rank + " von 5 in Werne · 18 % gesäubert");
    setText("ad-big", fmt(st.points) + " Punkte");
    setText("ad-cap", s.rank === 1 ? "Platz 1 · ihr führt" : "noch " + fmt(s.gap) + " Punkte bis Platz 1 · " + s.first.name);
    $("ad-bar").style.width = (s.rank === 1 ? 100 : (st.points / s.first.p) * 100).toFixed(1) + "%";
    setText("ad-ours", "Ihr: " + fmt(st.points));
    setText("ad-first", "Platz 1: " + (s.rank === 1 ? "ihr" : fmt(s.first.p))); coin("ad-first", s.rank !== 1);
    const own = tiles.filter((t) => t.team === "own" && (t.kind === "strong" || t.kind === "pale")).length;
    const cont = tiles.filter((t) => t.kind === "contested").length;
    setText("ad-count", own + " Kacheln · " + cont + " umkämpft");
    const best = tiles.filter((t) => t.kind === "potFull" && !st.today.has(t.i))
      .sort((a, b) => Math.hypot(a.x - S.x, a.y - S.y) - Math.hypot(b.x - S.x, b.y - S.y))[0];
    if (best) {
      setText("ad-mv-name", best.name);
      setText("ad-mv-sub", Math.max(50, Math.round((Math.hypot(best.x - S.x, best.y - S.y) * 3) / 10) * 10) + " m · voller Topf");
      setText("ad-mv-val", "+" + valueOf(best));
    }
  }

  function renderRanking(points: number, animate: boolean) {
    const rows = [...RIVALS, { name: "Zangenbande", c: "#7F77DD", p: points, m: 12 }].sort((a, b) => b.p - a.p);
    rows.forEach((r, i) => place(r.name, i, String(i + 1), r.p, animate));
    place(OPEN_TEAM.name, rows.length, "–", OPEN_TEAM.p, animate);
  }
  function place(name: string, i: number, rank: string, points: number, animate: boolean) {
    const el = root.querySelector<HTMLElement>('.ad-rk-row[data-n="' + name + '"]')!;
    if (!animate) el.style.transition = "none";
    el.style.transform = "translateY(" + i * 56 + "px)";
    el.querySelector(".ad-n")!.textContent = rank;
    el.querySelector(".ad-pt")!.textContent = fmt(points);
    if (!animate) { void el.offsetWidth; el.style.transition = ""; }
  }

  function reset() {
    resetTiles();
    for (const t of tiles) paint(t, false);
    Object.assign(st, { points: START_POINTS, before: START_POINTS, after: false, today: new Set(), secs: {}, scored: [], gain: 0 });
    labels();
    renderHome();
  }

  function startRound() {
    Object.assign(st, { scored: [], fresh: null, total: 0, target: null, drag: false, userMove: false, moved: false, cur: undefined, hold: 0.8, endAt: 0 });
    st.dot = { x: S.x, y: S.y }; st.cam = { x: S.x, y: S.y };
    $("ad-safety").hidden = true; $("ad-safe").setAttribute("aria-expanded", "false");
    toast.classList.remove("show");
    go("round");
    roundStep(0);
  }

  function setTarget(x: number, y: number, user: boolean) {
    st.target = {
      x: Math.max(4, Math.min(W * COLS + W / 2 - 4, x)),
      y: Math.max(4, Math.min(1.5 * R * (ROWS - 1) + 2 * R - 4, y)),
    };
    st.userMove = user;
    if (user) st.moved = true;
  }

  let toastTimer = 0;
  function score(t: Tile) {
    const val = valueOf(t);
    st.scored.push({ t, pot: t.pot, factor: t.factor, val });
    st.today.add(t.i); st.fresh = t; st.hold = st.t + 1.0;
    t.kind = "strong"; t.team = "own"; t.pot = 0;
    paint(t, true);
    labels();
    setText("ad-toast-v", "+" + val);
    toast.classList.add("show");
    clearTimeout(toastTimer);
    toastTimer = window.setTimeout(() => toast.classList.remove("show"), 2200);
    say("Kachel gewertet: " + t.name + ", plus " + val + " Punkte");
  }

  function roundStep(dt: number) {
    if (st.target) {
      const dx = st.target.x - st.dot.x, dy = st.target.y - st.dot.y, d = Math.hypot(dx, dy);
      const step = (st.userMove ? 320 : 150) * dt;
      if (reduced || d <= step) { st.dot.x = st.target.x; st.dot.y = st.target.y; if (!st.drag) st.target = null; }
      else { st.dot.x += (dx / d) * step; st.dot.y += (dy / d) * step; }
    }
    const f = reduced ? 1 : Math.min(1, dt * 4.5);
    st.cam.x += (st.dot.x - st.cam.x) * f; st.cam.y += (st.dot.y - st.cam.y) * f;
    cam.setAttribute("transform", "translate(" + DOT_X + " " + DOT_Y + ") scale(" + CAM_K + ") translate(" + (-st.cam.x).toFixed(2) + " " + (-st.cam.y).toFixed(2) + ")");
    dotEl.setAttribute("transform", "translate(" + st.dot.x.toFixed(2) + " " + st.dot.y.toFixed(2) + ")");

    const h = hexAt(st.dot.x, st.dot.y), t = tileAt(h.col, h.row);
    if (t !== st.cur) {
      if (st.fresh && t !== st.fresh) st.fresh = null;
      st.cur = t;
      if (t) {
        const pts = hexPoints(t.x, t.y);
        clipEl.setAttribute("points", pts); curEl.setAttribute("points", pts);
        fillEl.setAttribute("x", (t.x - W / 2 - 1).toFixed(1));
        setText("ad-tname", t.name);
      } else {
        curEl.setAttribute("points", ""); fillEl.setAttribute("height", "0");
        setText("ad-tname", "Außerhalb des Spielfelds");
      }
      labels(false);
    }
    if (t && (!st.paused || st.moved)) {
      st.secs[t.i] = (st.secs[t.i] || 0) + dt * SPEED;
      st.total += dt * SPEED;
      if (st.secs[t.i] >= NEED && !st.today.has(t.i)) score(t);
    }
    setText("ad-total", "Sammelzeit " + clock(st.total));
    if (!t) {
      setText("ad-rbig", "–"); coin("ad-rbig", false); setText("ad-rsmall", "Außerhalb des Spielfelds");
      setText("ad-rhint", "Geh zurück ins Gebiet, dann zählt die Zeit.");
      ring.setAttribute("stroke-dashoffset", String(RING));
      return;
    }
    const done = st.today.has(t.i);
    const secs = Math.min(NEED, st.secs[t.i] || 0);
    const frac = done ? 1 : secs / NEED;
    fillEl.setAttribute("y", (t.y + R - 2 * R * frac).toFixed(2));
    fillEl.setAttribute("height", (2 * R * frac).toFixed(2));
    ring.setAttribute("stroke-dashoffset", (RING * (1 - frac)).toFixed(1));
    ring.setAttribute("stroke", done ? "#EF9F27" : "#7F77DD");
    $("ad-rhex").style.background = fillOf(t);
    if (done) {
      const sc = st.scored.find((x) => x.t === t);
      setText("ad-rbig", sc ? "+" + sc.val : "✓"); coin("ad-rbig", !!sc);
      setText("ad-rsmall", st.fresh === t ? "Punkte · Kachel gewertet" : "Punkte · heute schon gewertet");
      setText("ad-rhint", st.fresh === t ? "Weiter sammeln oder Runde beenden" : "Weiter zur nächsten Kachel");
    } else {
      setText("ad-rbig", clock(secs)); coin("ad-rbig", false); setText("ad-rsmall", "von 10:00 in dieser Kachel");
      setText("ad-rhint", secs < 120 ? "Bleib in diesem Sechseck" : "Noch " + Math.ceil((NEED - secs) / 60) + " Min., dann zählt die Kachel");
    }
  }

  function endRound() { clearTimeout(toastTimer); toast.classList.remove("show"); openPhoto(); }
  function openPhoto() {
    st.amount = null; st.where = null;
    photoScr.classList.remove("shot"); frame.classList.remove("shot");
    for (const c of $$(".ad-chip")) c.setAttribute("aria-pressed", "false");
    for (const o of $$(".ad-opt")) o.setAttribute("aria-checked", "false");
    setText("ad-phint", ""); setText("ad-whint", "");
    go("photo");
  }
  function takePhoto() {
    photoScr.classList.add("shot"); frame.classList.add("shot");
    const fl = $("ad-flash"); fl.classList.remove("go"); void fl.offsetWidth; if (!reduced) fl.classList.add("go");
    say("Foto aufgenommen. Wie viel ist es?");
  }
  function pickAmount(v: string) {
    st.amount = v; setText("ad-phint", "");
    for (const c of $$(".ad-chip")) c.setAttribute("aria-pressed", String(c.dataset.v === v));
  }
  function toWhere() {
    if (!st.amount) { setText("ad-phint", "Wähle die Menge, auch ein halber Sack zählt."); return; }
    go("where");
  }
  function pickWhere(v: string) {
    st.where = v; setText("ad-whint", "");
    for (const o of $$(".ad-opt")) o.setAttribute("aria-checked", String(o.dataset.v === v));
  }
  function finish() {
    if (!st.where) { setText("ad-whint", "Wähle aus, wohin der Sack kommt."); return; }
    showResult();
  }
  function showResult() {
    const n = st.scored.length;
    const base = 5 * n, pot = st.scored.reduce((a, x) => a + Math.round(x.pot * x.factor), 0);
    const was = standing(st.points);
    st.gain = base + pot; st.before = st.points; st.points += st.gain;
    const now = standing(st.points);
    const box = root.querySelector(".ad-scr-result") as HTMLElement;
    box.classList.toggle("none", n === 0);
    if (n === 0) {
      const t = st.cur || S, m = Math.floor(Math.min(NEED, st.secs[t.i] || 0) / 60);
      setText("ad-none", m + " von 10 Minuten in dieser Kachel. Heute noch " + (10 - m) + ", dann zählt sie.");
    } else {
      setText("ad-gain", "+" + (reduced ? st.gain : 0));
      setText("ad-rline", n === 1 ? st.scored[0].t.name + " ist jetzt eure Farbe." : n + " Kacheln sind jetzt eure Farbe.");
      setText("ad-base-x", n > 1 ? n + " × 5" : ""); setText("ad-base", String(base));
      setText("ad-pot-x", st.scored.map((x) => (x.factor > 1 ? x.pot + " × " + String(x.factor).replace(".", ",") : String(x.pot))).join(" + "));
      setText("ad-pot", String(pot));
      setText("ad-gap", was.rank === 1 && now.rank === 1 ? "Platz 1" : fmt(was.gap) + " → " + fmt(now.gap));
      setText("ad-gapmsg", now.rank === 1 ? (was.rank === 1 ? "Ihr bleibt auf Platz 1." : "Ihr seid jetzt auf Platz 1.") : "");
      const bar = $("ad-gapbar");
      bar.style.transition = "none";
      bar.style.width = (was.rank === 1 ? 100 : (st.before / was.first.p) * 100).toFixed(1) + "%";
      void bar.offsetWidth; bar.style.transition = "";
    }
    go("result");
    say(n ? "Plus " + st.gain + " Punkte für Zangenbande" : "Noch nicht gewertet");
  }
  function resultStep() {
    if (st.scored.length === 0) return;
    setText("ad-gain", "+" + (reduced ? st.gain : Math.round(st.gain * Math.min(1, st.t / 0.9))));
    if (st.t > 0.45) once("bar", () => {
      const s = standing(st.points);
      $("ad-gapbar").style.width = (s.rank === 1 ? 100 : (st.points / s.first.p) * 100).toFixed(1) + "%";
    });
  }
  function backHome() { st.after = true; go("home"); }
  function scoreRoute() {
    for (const t of ROUTE) {
      st.scored.push({ t, pot: t.pot, factor: t.factor, val: valueOf(t) });
      st.today.add(t.i); t.kind = "strong"; t.team = "own"; t.pot = 0; paint(t, false);
    }
    st.cur = B;
    labels();
  }

  // Selbstlauf: entscheidet je Bild aus dem Zustand, was als Nächstes passiert. So kann man jederzeit
  // eingreifen, und nach einer Pause geht es dort weiter, wo man steht.
  function director() {
    const s = st.scene, t = st.t;
    if (s === "home") {
      if (!st.after) { if (t > 1.7) once("p", () => press("ad-tab-run")); if (t > 2.1) startRound(); }
      else { if (t > 2.0) once("p", () => press("ad-tab-rank")); if (t > 2.4) go("ranking"); }
    } else if (s === "round") {
      const next = ROUTE.find((x) => !st.today.has(x.i));
      if (next) { if (st.cur !== next && !st.target && t > st.hold) setTarget(next.x, next.y, false); }
      else {
        if (!st.endAt) st.endAt = t + 1.3;
        if (t > st.endAt - 0.35) once("p", () => press("ad-end"));
        if (t > st.endAt) endRound();
      }
    } else if (s === "photo") {
      if (t > 0.6) once("p1", () => press("ad-shutter"));
      if (t > 0.9) once("shot", takePhoto);
      if (t > 1.9) once("amt", () => { pickAmount("1"); press("ad-chips"); });
      if (t > 2.6) once("p2", () => press("ad-next"));
      if (t > 2.9) toWhere();
    } else if (s === "where") {
      if (t > 0.9) once("w", () => pickWhere("tonne"));
      if (t > 1.6) once("p", () => press("ad-finish"));
      if (t > 1.9) finish();
    } else if (s === "result") {
      if (t > 4.0) once("p", () => press("ad-home"));
      if (t > 4.3) backHome();
    } else if (s === "ranking") {
      if (t > 0.5) once("mv", () => renderRanking(st.points, true));
      if (t > 4.6) { reset(); go("home"); }
    }
  }

  function syncPlay() {
    const running = st.auto && !st.paused;
    setText("ad-play-t", running ? "Pause" : "Abspielen");
    $("ad-play-icon").setAttribute("d", running ? "M7 5h3.5v14H7zM13.5 5H17v14h-3.5z" : "M8 5v14l11-7z");
  }
  function takeover() { st.auto = false; st.idle = 0; syncPlay(); }

  let last = 0, raf = 0, inView = false;
  function tick(now: number) {
    const dt = Math.min(0.05, (now - (last || now)) / 1000);
    last = now;
    st.t += dt;
    if (st.auto && !st.paused) director();
    else if (!st.paused) { st.idle += dt; if (st.idle > 15) { st.auto = true; syncPlay(); } }
    if (st.scene === "round") roundStep(dt);
    if (st.scene === "result") resultStep();
    if (st.scene === "ranking" && !st.auto) once("mv", () => renderRanking(st.points, true));
    raf = requestAnimationFrame(tick);
  }
  const run = () => { if (!raf && inView && !document.hidden) { last = 0; raf = requestAnimationFrame(tick); } };
  const stop = () => { cancelAnimationFrame(raf); raf = 0; };
  const io = new IntersectionObserver((e) => { inView = e[0].isIntersecting; if (inView) run(); else stop(); });
  io.observe(root);
  const onVisibility = () => (document.hidden ? stop() : run());
  document.addEventListener("visibilitychange", onVisibility);

  // Eingaben
  const on = <K extends keyof HTMLElementEventMap>(el: Element, type: K, fn: (e: HTMLElementEventMap[K]) => void, capture = false) =>
    el.addEventListener(type, fn as EventListener, capture);
  const phone = root.querySelector(".ad-phone")!;
  on(phone, "pointerdown", takeover, true);
  on(phone, "keydown", (e) => { if (e.key !== "Tab") takeover(); }, true);
  const rmap = $("ad-rmap");
  const aim = (e: PointerEvent) => {
    const r = rmap.getBoundingClientRect(), k = r.width / 390;
    const sx = (e.clientX - r.left) / k, sy = (e.clientY - r.top) / k;
    setTarget(st.cam.x + (sx - DOT_X) / CAM_K, st.cam.y + (sy - DOT_Y) / CAM_K, true);
  };
  on(rmap, "pointerdown", (e) => { st.drag = true; aim(e); });
  on(rmap, "pointermove", (e) => { if (st.drag) aim(e); });
  for (const type of ["pointerup", "pointercancel", "pointerleave"] as const) on(rmap, type, () => { st.drag = false; });
  on(rmap, "keydown", (e) => {
    const from = st.target ? hexAt(st.target.x, st.target.y) : st.cur ? { col: st.cur.col, row: st.cur.row } : hexAt(st.dot.x, st.dot.y);
    const odd = from.row & 1;
    let to: { col: number; row: number } | null = null;
    if (e.key === "ArrowLeft") to = { col: from.col - 1, row: from.row };
    else if (e.key === "ArrowRight") to = { col: from.col + 1, row: from.row };
    else if (e.key === "ArrowUp" || e.key === "ArrowDown") {
      to = { col: st.upLeft ? from.col - 1 + odd : from.col + odd, row: from.row + (e.key === "ArrowUp" ? -1 : 1) };
      st.upLeft = !st.upLeft;
    } else return;
    e.preventDefault();
    const t = tileAt(to.col, to.row);
    if (t) setTarget(t.x, t.y, true);
  });

  on($("ad-tab-run"), "click", () => { reset(); startRound(); });
  on($("ad-tab-home"), "click", () => go("home"));
  on($("ad-tab-rank"), "click", () => go("ranking"));
  on($("ad-end"), "click", endRound);
  on($("ad-safe"), "click", () => {
    const sf = $("ad-safety"); sf.hidden = !sf.hidden;
    $("ad-safe").setAttribute("aria-expanded", String(!sf.hidden));
  });
  on($("ad-shutter"), "click", takePhoto);
  for (const c of $$(".ad-chip")) on(c, "click", () => pickAmount(c.dataset.v!));
  on($("ad-next"), "click", toWhere);
  on($("ad-back"), "click", () => go("photo"));
  for (const o of $$(".ad-opt")) on(o, "click", () => pickWhere(o.dataset.v!));
  on($("ad-finish"), "click", finish);
  on($("ad-home"), "click", backHome);
  on($("ad-play"), "click", () => {
    if (st.auto && !st.paused) { st.paused = true; st.auto = false; }
    else { st.paused = false; st.auto = true; st.idle = 0; }
    syncPlay();
  });
  for (const b of $$("[data-step]")) {
    on(b, "click", () => {
      const n = +b.dataset.step!;
      reset();
      if (n === 1) go("home");
      else if (n === 2) {
        startRound();
        if (reduced) { st.dot = { x: A.x, y: A.y }; st.cam = { ...st.dot }; st.secs[A.i] = 380; roundStep(0); }
      } else {
        scoreRoute();
        if (n === 3) openPhoto();
        else { pickAmount("1"); pickWhere("tonne"); showResult(); }
      }
      if (!st.paused) { st.auto = true; st.idle = 0; syncPlay(); }
    });
  }

  reset();
  go("home");
  syncPlay();

  return () => {
    stop();
    io.disconnect();
    document.removeEventListener("visibilitychange", onVisibility);
    clearTimeout(toastTimer);
    resetTiles();
  };
}
