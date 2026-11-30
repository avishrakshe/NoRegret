// NoRegret simulation -> summary + SVG charts. Zero dependencies: `node sim/plot.mjs`
// Reads sim/out/epochs.csv (written by `forge test --match-contract SimulationTest`).
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";

const csv = readFileSync(new URL("./out/epochs.csv", import.meta.url), "utf8").trim().split(/\r?\n/);
const head = csv[0].split(",");
const rows = csv.slice(1).map((l) => Object.fromEntries(l.split(",").map((v, i) => [head[i], v])));
const W = 1e18;
const N = 4;
const NAMES = ["Passive full-range (benchmark)", "Momentum (wide)", "Mean-reversion (narrow)", "Trend jumper (narrow, overshoots)"];
const SHORT = ["Passive", "Momentum", "Mean-reversion", "Jumper"];
// validated categorical palette (dark surface #191919): blue, orange, aqua, yellow, magenta, violet
const COL = ["#338ced", "#e76624", "#00a888", "#d28e05"];
const C_NR = "#9887ef";
const C_EQ = "#e24d8b";
const BG = "#191919", INK = "#efefef", INK2 = "#9c9c9c", GRID = "#383838";

const num = (r, k) => Number(r[k]) / W;
const switchEpoch = rows.find((r) => r.regime === "range")?.epoch ?? null;

// ---- accounting (additive per-epoch excess returns vs holding, the quantity Hedge optimises) ----
const cum = Array(N).fill(0);
let nr = 0, eq = 0;
const series = { nr: [], eq: [], cur: [...Array(N)].map(() => []) };
for (let t = 1; t < rows.length; t++) {
  const prev = rows[t - 1], r = rows[t];
  const s = [...Array(N)].map((_, i) => num(r, `s${i}`));
  const a = [...Array(N)].map((_, i) => num(prev, `a${i}`));
  s.forEach((v, i) => { cum[i] += v; series.cur[i].push(cum[i]); });
  nr += s.reduce((acc, v, i) => acc + a[i] * v, 0);
  eq += s.reduce((x, y) => x + y, 0) / N;
  series.nr.push(nr);
  series.eq.push(eq);
}
const T = rows.length - 1;
function perRegime() {
  const out = {};
  for (const reg of ["trend", "range"]) {
    const c = Array(N).fill(0);
    let n = 0;
    for (let t = 1; t < rows.length; t++) {
      if (rows[t].regime !== reg) continue;
      const a = [...Array(N)].map((_, i) => num(rows[t - 1], `a${i}`));
      for (let i = 0; i < N; i++) {
        const s = num(rows[t], `s${i}`);
        c[i] += s;
        n += a[i] * s;
      }
    }
    out[reg] = { noRegret: n, ...Object.fromEntries(NAMES.map((nm, i) => [nm, c[i]])) };
  }
  return out;
}
const best = cum.indexOf(Math.max(...cum));
const last = rows[rows.length - 1];
const summary = {
  epochs: T,
  regimeSwitchAtEpoch: Number(switchEpoch),
  cumulativeExcessVsHodl: {
    noRegret: nr,
    passiveOnly: cum[0],
    equalWeight: eq,
    bestSingleInHindsight: { curator: NAMES[best], value: cum[best] },
    perCurator: Object.fromEntries(NAMES.map((n, i) => [n, cum[i]])),
  },
  regretVsBestInHindsight: cum[best] - nr,
  finalNavOverHodl: Number(last.nav) / Number(last.hodl),
  finalAllocation: Object.fromEntries(NAMES.map((n, i) => [n, num(last, `a${i}`)])),
  finalCuratedFeePips: Number(last.fee),
  perRegime: perRegime(),
  maxIdleShareOfNav: Math.max(...rows.slice(1).map((r) => Number(r.idleValue) / Number(r.nav))),
  meanIdleShareOfNav: rows.slice(1).reduce((s, r) => s + Number(r.idleValue) / Number(r.nav), 0) / T,
};
mkdirSync(new URL("./charts/", import.meta.url), { recursive: true });
writeFileSync(new URL("./out/summary.json", import.meta.url), JSON.stringify(summary, null, 2));
console.log(JSON.stringify(summary, null, 2));

// ---- tiny SVG toolkit ----
const fmtPct = (v, d = 1) => `${(v * 100).toFixed(d)}%`;
function frame({ title, subtitle, w = 880, h = 440, yMin, yMax, yTicks, yFmt, legend }) {
  const m = { l: 64, r: 215, t: 106, b: 44 };
  const pw = w - m.l - m.r, ph = h - m.t - m.b;
  const x = (e) => m.l + (e / T) * pw;
  const y = (v) => m.t + ph - ((v - yMin) / (yMax - yMin)) * ph;
  let s = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${w} ${h}" width="${w}" height="${h}" font-family="Inter,Segoe UI,Helvetica,Arial,sans-serif">`;
  s += `<rect width="${w}" height="${h}" rx="14" fill="${BG}"/>`;
  s += `<text x="${m.l}" y="30" fill="${INK}" font-size="17" font-weight="600">${title}</text>`;
  s += `<text x="${m.l}" y="50" fill="${INK2}" font-size="12">${subtitle}</text>`;
  // legend row
  let lx = m.l;
  for (const it of legend) {
    s += it.dash
      ? `<line x1="${lx}" y1="68" x2="${lx + 18}" y2="68" stroke="${it.c}" stroke-width="2" stroke-dasharray="5 3"/>`
      : `<rect x="${lx}" y="63" width="18" height="10" rx="2" fill="${it.c}"/>`;
    s += `<text x="${lx + 24}" y="72" fill="${INK2}" font-size="11.5">${it.n}</text>`;
    lx += 40 + it.n.length * 6.9;
  }
  for (const v of yTicks) {
    s += `<line x1="${m.l}" x2="${m.l + pw}" y1="${y(v)}" y2="${y(v)}" stroke="${GRID}" stroke-width="1"/>`;
    s += `<text x="${m.l - 8}" y="${y(v) + 4}" fill="${INK2}" font-size="11" text-anchor="end">${yFmt(v)}</text>`;
  }
  for (let e = 0; e <= T; e += 8) s += `<text x="${x(e)}" y="${h - 20}" fill="${INK2}" font-size="11" text-anchor="middle">${e}</text>`;
  s += `<text x="${m.l + pw / 2}" y="${h - 4}" fill="${INK2}" font-size="11" text-anchor="middle">epoch (1 epoch = 1 day)</text>`;
  // regime marker is returned separately so callers draw it ON TOP of filled areas
  let marker = "";
  if (switchEpoch) {
    const sx = x(Number(switchEpoch) - 1);
    marker += `<line x1="${sx}" x2="${sx}" y1="${m.t - 4}" y2="${m.t + ph}" stroke="${INK}" stroke-opacity="0.7" stroke-width="1.5" stroke-dasharray="4 4"/>`;
    marker += `<text x="${sx - 6}" y="${m.t - 8}" fill="${INK2}" font-size="11" text-anchor="end">trending ←</text>`;
    marker += `<text x="${sx + 6}" y="${m.t - 8}" fill="${INK2}" font-size="11">→ mean-reverting</text>`;
  }
  return { s, x, y, m, pw, ph, w, h, marker };
}
const path = (pts) => pts.map(([px, py], i) => `${i ? "L" : "M"}${px.toFixed(1)},${py.toFixed(1)}`).join("");
const label = (f, px, py, text, c) =>
  `<circle cx="${px}" cy="${py}" r="4" fill="${c}" stroke="${BG}" stroke-width="2"/><text x="${px + 9}" y="${py + 4}" fill="${INK}" font-size="11.5">${text}</text>`;

// ---- chart 1: capital allocation (stacked area) ----
{
  const f = frame({
    title: "Where NoRegret puts the capital",
    subtitle: "Allocation per curator after each roll (Hedge weights → floor 4% / cap 70%). Same pool, same order flow.",
    yMin: 0, yMax: 1, yTicks: [0, 0.25, 0.5, 0.75, 1], yFmt: (v) => fmtPct(v, 0),
    legend: SHORT.map((n, i) => ({ n, c: COL[i] })),
  });
  let s = f.s;
  const base = rows.map(() => 0);
  for (let i = 0; i < N; i++) {
    const top = rows.map((r, k) => base[k] + num(r, `a${i}`));
    const pts = rows.map((r, k) => [f.x(k), f.y(top[k])]);
    const bot = rows.map((r, k) => [f.x(k), f.y(base[k])]).reverse();
    s += `<path d="${path(pts)}L${path(bot).slice(1)}Z" fill="${COL[i]}" stroke="${BG}" stroke-width="2" stroke-linejoin="round"><title>${NAMES[i]}</title></path>`;
    const k = rows.length - 1;
    s += `<text x="${f.x(k) + 8}" y="${f.y((base[k] + top[k]) / 2) + 4}" fill="${INK}" font-size="11.5">${SHORT[i]} ${fmtPct(num(rows[k], `a${i}`), 0)}</text>`;
    top.forEach((v, k2) => (base[k2] = v));
  }
  writeFileSync(new URL("./charts/allocation.svg", import.meta.url), s + f.marker + "</svg>");
}

// ---- chart 2: cumulative excess return vs holding ----
{
  const all = [...series.nr, ...series.eq, ...series.cur.flat(), 0];
  const lo = Math.min(...all), hi = Math.max(...all);
  const step = [0.005, 0.01, 0.02, 0.025, 0.05, 0.1].find((s) => (hi - lo) / s <= 6) ?? 0.1;
  const ticks = [];
  for (let v = Math.ceil(lo / step) * step; v <= hi + 1e-12; v += step) ticks.push(v);
  const f = frame({
    title: "Cumulative excess return vs simply holding",
    subtitle: "Σ per-epoch score (V_end + fees − V_hodl)/V_start at the oracle price. NoRegret = capital-weighted by its own allocations.",
    yMin: lo - step * 0.1, yMax: hi + step * 0.1, yTicks: ticks, yFmt: (v) => fmtPct(v, 1),
    legend: [{ n: "NoRegret", c: C_NR }, { n: "Equal weight", c: C_EQ, dash: true }, ...SHORT.map((n, i) => ({ n, c: COL[i], dash: i !== best }))],
  });
  let s = f.s;
  s += `<line x1="${f.m.l}" x2="${f.m.l + f.pw}" y1="${f.y(0)}" y2="${f.y(0)}" stroke="${INK2}" stroke-width="1"/>`;
  const line = (arr, c, wdt, dash) =>
    `<path d="${path(arr.map((v, k) => [f.x(k + 1), f.y(v)]))}" fill="none" stroke="${c}" stroke-width="${wdt}" stroke-linejoin="round" stroke-linecap="round"${dash ? ' stroke-dasharray="6 4"' : ""}/>`;
  series.cur.forEach((arr, i) => (s += line(arr, COL[i], i === best ? 2 : 1.5, i !== best)));
  s += line(series.eq, C_EQ, 1.5, true);
  s += line(series.nr, C_NR, 3, false);
  const lastX = f.x(T);
  const labs = [
    [series.nr.at(-1), `NoRegret ${fmtPct(nr, 2)}`, C_NR],
    [cum[best], `Best in hindsight (${SHORT[best]}) ${fmtPct(cum[best], 2)}`, COL[best]],
    [cum[0], `Passive only ${fmtPct(cum[0], 2)}`, COL[0]],
    [eq, `Equal weight ${fmtPct(eq, 2)}`, C_EQ],
  ].sort((a, b) => b[0] - a[0]);
  let prevY = -1e9;
  for (const [v, t, c] of labs) {
    let py = f.y(v);
    if (py - prevY < 15) py = prevY + 15;
    prevY = py;
    s += label(f, lastX, f.y(v), "", c) + `<text x="${lastX + 9}" y="${py + 4}" fill="${INK}" font-size="11">${t}</text>`;
  }
  writeFileSync(new URL("./charts/excess.svg", import.meta.url), s + f.marker + "</svg>");
}

// ---- chart 3: market price path ----
{
  const p = rows.map((r) => Math.pow(1.0001, Number(r.tick)));
  const lo = Math.min(...p), hi = Math.max(...p);
  const f = frame({
    title: "Simulated market (oracle) price",
    subtitle: "GBM in log-price: drift + noise for 32 days, then mean-reverting (Ornstein–Uhlenbeck) with higher volatility.",
    h: 300, yMin: lo * 0.95, yMax: hi * 1.05, yTicks: [1, 1.5, 2, 2.5].filter((v) => v >= lo * 0.95 && v <= hi * 1.05),
    yFmt: (v) => v.toFixed(1), legend: [{ n: "token0 price in token1", c: INK2 }],
  });
  let s = f.s + f.marker + `<path d="${path(p.map((v, k) => [f.x(k), f.y(v)]))}" fill="none" stroke="${INK}" stroke-width="2"/>`;
  writeFileSync(new URL("./charts/price.svg", import.meta.url), s + "</svg>");
}
console.log("charts written to sim/charts/");
