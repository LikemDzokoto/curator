// Draws the README images. Run from the repo root: node docs/images/make.js
// Replay figures are read from evidence/results.json. Attack figures are the Foundry results in the README.
const fs = require("fs");
const R = require("../../evidence/results.json");

const C = {
  bg: "#0f1011", card: "#191919", line: "#2c2c2c", ink: "#f4f4f3", ink2: "#b4b3ad", mute: "#8a8982",
  blue: "#3987e5", orange: "#d95926", aqua: "#199e70", yellow: "#c98500",
  good: "#0ca30c", warn: "#fab219", bad: "#d03b3b",
};
const esc = (s) => String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;");
const t = (x, y, s, o = {}) =>
  `<text x="${x}" y="${y}" font-size="${o.size || 14}" fill="${o.fill || C.ink}" font-weight="${o.weight || 400}" text-anchor="${o.anchor || "start"}"${o.mono ? ' font-family="ui-monospace,SFMono-Regular,Consolas,monospace"' : ""}${o.spacing ? ` letter-spacing="${o.spacing}"` : ""}>${esc(s)}</text>`;
const rect = (x, y, w, h, o = {}) =>
  `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${o.r ?? 10}" fill="${o.fill || C.card}"${o.stroke ? ` stroke="${o.stroke}" stroke-width="${o.sw || 1}"` : ""}${o.dash ? ` stroke-dasharray="${o.dash}"` : ""}${o.op ? ` opacity="${o.op}"` : ""}/>`;
const line = (x1, y1, x2, y2, stroke = C.line, w = 1, dash) =>
  `<line x1="${x1}" y1="${y1}" x2="${x2}" y2="${y2}" stroke="${stroke}" stroke-width="${w}"${dash ? ` stroke-dasharray="${dash}"` : ""}/>`;
const arrow = (x1, y1, x2, y2, stroke = C.mute) => {
  const a = Math.atan2(y2 - y1, x2 - x1), p = (d) => `${x2 - 9 * Math.cos(a + d)},${y2 - 9 * Math.sin(a + d)}`;
  return line(x1, y1, x2, y2, stroke, 2) + `<polygon points="${x2},${y2} ${p(0.45)} ${p(-0.45)}" fill="${stroke}"/>`;
};
const pill = (x, y, label, color, w) => rect(x, y, w, 24, { r: 12, fill: color, op: 0.18 }) + t(x + w / 2, y + 16.5, label, { size: 12, weight: 700, anchor: "middle" }) + `<circle cx="${x + 13}" cy="${y + 12}" r="4" fill="${color}"/>`;
function save(name, w, h, title, body) {
  fs.writeFileSync(`docs/images/${name}.svg`,
    `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}" font-family="-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif" role="img" aria-label="${esc(title)}"><title>${esc(title)}</title>${rect(0, 0, w, h, { r: 16, fill: C.bg })}${body}</svg>\n`);
}
const head = (title, sub) => t(32, 44, title, { size: 22, weight: 700 }) + t(32, 68, sub, { size: 13.5, fill: C.ink2 });

// 1. Hero
{
  let s = t(40, 66, "Mandate", { size: 38, weight: 800 }) +
    t(40, 100, "A fence around the curator. A receipt for every move.", { size: 19, fill: C.ink2 }) +
    pill(790, 44, "Unichain Sepolia", C.good, 170);
  const cards = [
    ["BEFORE THE MOVE", "Refused", "A same-block price push that would have", "cost depositors 5.4067 of 2000 (test)", C.blue],
    ["AFTER THE MOVE", "Priced", "Each rebalance is compared with the", "position it replaced, after one hour", C.aqua],
    ["AT ANY TIME", "Exit", "Withdrawals never read the curator,", "the oracle or a receipt", C.yellow],
  ];
  cards.forEach(([k, big, l1, l2, col], i) => {
    const x = 40 + i * 312;
    s += rect(x, 132, 296, 168) + rect(x, 132, 296, 4, { r: 2, fill: col }) +
      t(x + 22, 170, k, { size: 11.5, weight: 700, fill: C.mute, spacing: 1.4 }) +
      t(x + 22, 218, big, { size: 36, weight: 800 }) +
      t(x + 22, 252, l1, { size: 13, fill: C.ink2 }) + t(x + 22, 272, l2, { size: 13, fill: C.ink2 });
  });
  save("hero", 1000, 330, "Mandate: moves outside the mandate are refused, moves that pass are priced, and withdrawal stays open", s);
}

// 2. The loop
{
  let s = head("One rebalance, start to finish", "The curator can only ask. The hook decides, then keeps score.");
  const box = (x, y, w, h, title, lines, col) => rect(x, y, w, h, { stroke: col || C.line, sw: col ? 1.5 : 1 }) +
    t(x + w / 2, y + 28, title, { size: 15, weight: 700, anchor: "middle" }) +
    lines.map((l, i) => t(x + w / 2, y + 50 + i * 18, l, { size: 12, fill: C.ink2, anchor: "middle" })).join("");
  s += box(32, 150, 160, 100, "1. Curator signs", ["a rebalance intent", "(EIP-712)"]);
  s += box(232, 150, 150, 100, "2. Anyone sends", ["the signed intent", "to the hook"]);
  s += box(422, 100, 220, 200, "3. The gate", ["signature and nonce", "range shift and width", "share of value moved", "number and spacing", "spot vs block open", "block open vs Chainlink"], C.blue);
  s += box(702, 112, 266, 88, "4. Move + open receipt", ["snapshot of what it replaced"], C.aqua);
  s += box(702, 312, 266, 88, "5. Settle after 1 hour", ["new position minus “did nothing”"], C.aqua);
  s += box(422, 340, 220, 78, "Refused", ["transaction reverts, nothing moves"], C.bad);
  s += arrow(192, 200, 230, 200) + arrow(382, 200, 420, 200) + arrow(642, 156, 700, 156, C.aqua) + arrow(835, 200, 835, 310, C.aqua) + arrow(532, 300, 532, 338, C.bad);
  s += t(662, 144, "pass", { size: 11.5, fill: C.ink2, anchor: "middle" }) + t(546, 324, "any check fails", { size: 11.5, fill: C.ink2 });
  s += rect(32, 340, 350, 78, { dash: "5 5", fill: "none", stroke: C.yellow }) + t(207, 372, "Withdraw: always open", { size: 15, weight: 700, anchor: "middle" }) + t(207, 394, "does not pass through the gate", { size: 12, fill: C.ink2, anchor: "middle" });
  save("loop", 1000, 446, "A signed intent passes the gate and opens a receipt, or reverts; withdrawal does not pass through the gate", s);
}

// 3. The fence
{
  let s = head("What the curator can and cannot touch", "The shipped mandate. Fixed at deployment: no setter, no owner, no upgrade.");
  s += t(32, 112, "The vault’s capital", { size: 13, weight: 700 });
  s += rect(32, 124, 186, 58, { r: 8, fill: C.yellow, op: 0.22 }) + rect(32, 124, 186, 58, { r: 8, fill: "none", stroke: C.yellow }) +
    t(125, 149, "Floor · 20%", { weight: 700, anchor: "middle" }) + t(125, 169, "of the first deposit: locked", { size: 11.5, fill: C.ink2, anchor: "middle" });
  s += rect(222, 124, 746, 58, { r: 8, fill: C.blue, op: 0.16 }) + rect(222, 124, 746, 58, { r: 8, fill: "none", stroke: C.blue }) +
    t(595, 149, "Curator ranges (up to 3) + idle tokens", { weight: 700, anchor: "middle" }) + t(595, 169, "moved only through the gate; the curator never holds the tokens", { size: 11.5, fill: C.ink2, anchor: "middle" });
  const lim = [
    ["50%", "of value may move per day"], ["4", "rebalances per day, 1 hour apart"], ["1200", "ticks: furthest a range centre shifts (~12%)"],
    ["600 – 12000", "ticks: allowed range width"], ["±150", "ticks of price tolerance per check (~1.5%)"], ["3 days", "of silence, then anyone forces passive"],
  ];
  lim.forEach(([big, label], i) => {
    const x = 32 + (i % 3) * 316, y = 208 + Math.floor(i / 3) * 104;
    s += rect(x, y, 304, 90) + t(x + 20, y + 44, big, { size: 28, weight: 800 }) + t(x + 20, y + 70, label, { size: 12.5, fill: C.ink2 });
  });
  save("fence", 1000, 432, "A 20 percent floor is out of reach; daily move, count, shift, width, price and silence limits bound the rest", s);
}

// 4. A real receipt from the replay
{
  const r = R.receipts.c[0], a = r.actual_legs_usd, c = r.counterfactual_legs_usd;
  const f = (n) => n.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  let s = head("Reading a Decision Receipt", "Decision 1 of the replay of real swaps: synthetic curator inside the bounds, 20 Nov 2026, settled 24 h later (USD).");
  const col = (x, title, sub, rows, total, color) => {
    let o = rect(x, 92, 340, 232) + rect(x, 92, 340, 4, { r: 2, fill: color }) + t(x + 22, 128, title, { size: 16, weight: 700 }) + t(x + 22, 148, sub, { size: 12, fill: C.ink2 });
    rows.forEach(([k, v], i) => { o += t(x + 22, 184 + i * 28, k, { fill: C.ink2, mono: true, size: 13 }) + t(x + 318, 184 + i * 28, f(v), { anchor: "end", mono: true, size: 13 }); });
    return o + line(x + 22, 266, x + 318, 266, C.mute, 1, "4 4") + t(x + 22, 300, "total", { weight: 700 }) + t(x + 318, 302, f(total), { anchor: "end", size: 22, weight: 800 });
  };
  s += col(32, "What the move made", "new range, 1466 – 1863", [["position", a.position], ["fees earned", a.fees], ["left idle", a.idle]], r.actual_usd, C.aqua);
  s += col(388, "Had nothing happened", "old range, 1615 – 2053", [["position", c.position], ["fees earned", c.fees]], r.counterfactual_usd, C.mute);
  s += rect(744, 92, 224, 232, { stroke: C.orange, sw: 1.5 }) + t(856, 128, "RECEIPT", { size: 12, weight: 700, fill: C.mute, anchor: "middle", spacing: 2 }) +
    t(856, 200, r.receipt_usd.toFixed(2), { size: 46, weight: 800, anchor: "middle" }) + pill(787, 222, "lost to no move", C.orange, 138) +
    t(856, 280, "Idle tokens earn no fees:", { size: 12, fill: C.ink2, anchor: "middle" }) + t(856, 298, "the vault never swaps.", { size: 12, fill: C.ink2, anchor: "middle" });
  save("receipt", 1000, 348, `Receipt: ${f(r.actual_usd)} actual minus ${f(r.counterfactual_usd)} had nothing happened equals ${r.receipt_usd.toFixed(2)} USD`, s);
}

// 5. Attack scoreboard
{
  const rows = [
    ["A-1", "Same-block price push", "REFUSED", "saves 5.4067 of 2000"], ["A-2", "Push held to next block", "REFUSED", "Chainlink check"],
    ["A-3", "Push before settlement", "REFUSED", "would have read +22.16"], ["A-7", "Donation to inflate a receipt", "REFUSED", "donations disabled"],
    ["A-4", "Bad move, then a fix", "NO GAIN", "nets about zero"], ["A-6", "Deposit sandwich", "NO GAIN", "same as adding directly"],
    ["A-8", "Silent curator", "EXIT SAFE", "all exit 1 to 3 wei off fair"], ["A-8", "Malicious curator", "BOUNDED", "moved 40%, 32%, 32% over 3 days"],
    ["A-5", "Churn inside the bounds", "NOT STOPPED", "about 3 bps lost"],
  ];
  const color = { REFUSED: C.good, "NO GAIN": C.good, "EXIT SAFE": C.good, BOUNDED: C.warn, "NOT STOPPED": C.bad };
  let s = head("Nine attacks, run against the real hook and pool", "Foundry, test tokens and a mock oracle. The last two rows are where the protection ends.");
  rows.forEach(([id, name, verdict, note], i) => {
    const y = 90 + i * 40;
    s += rect(32, y, 936, 34, { r: 7 }) + t(50, y + 22, id, { mono: true, size: 12.5, fill: C.mute }) + t(104, y + 22, name, { size: 14 }) +
      pill(430, y + 5, verdict, color[verdict], 150) + t(612, y + 22, note, { size: 13, fill: C.ink2 });
  });
  save("attacks", 1000, 468, "Attack results: seven refused, without gain or safe to exit, one bounded, one not stopped", s);
}

// 6. Replay: price, bounded range and refused moves
const H = R.series_hourly, T = H.time, X0 = 76, X1 = 948;
const sx = (v) => X0 + ((v - T[0]) / (T.at(-1) - T[0])) * (X1 - X0);
const days = (y0, y1) => [0, 2, 4, 6, 8, 10, 12, 14].map((d) => {
  const v = T[0] + d * 86400, x = sx(Math.min(v, T.at(-1)));
  return line(x, y0, x, y1) + t(x, y1 + 20, `Nov ${17 + d}`.replace("Nov 31", "Dec 1"), { size: 11.5, fill: C.mute, anchor: "middle" });
}).join("");
const path = (vals, sy) => vals.map((v, i) => `${i ? "L" : "M"}${sx(T[i]).toFixed(1)} ${sy(v).toFixed(1)}`).join("");
{
  const sy = (v) => 380 - ((v - 1400) / 700) * 280;
  let s = head("14 days of real ETH/USDC: where the range sat", `${(88759).toLocaleString("en-US")} mainnet swaps. Policy is synthetic, swaps are real. USDC per ETH, hourly.`);
  for (let v = 1400; v <= 2100; v += 100) s += line(X0, sy(v), X1, sy(v)) + t(X0 - 10, sy(v) + 4, v, { size: 11.5, fill: C.mute, anchor: "end" });
  s += days(100, 380);
  const top = H.c_range_usd.map((r, i) => `${i ? "L" : "M"}${sx(T[i]).toFixed(1)} ${sy(r[1]).toFixed(1)}`).join("");
  const bot = H.c_range_usd.map((r, i) => `L${sx(T[i]).toFixed(1)} ${sy(r[0]).toFixed(1)}`).reverse().join("");
  s += `<path d="${top}${bot}Z" fill="${C.blue}" opacity="0.18"/>` + `<path d="${path(H.price_usd, sy)}" fill="none" stroke="${C.ink}" stroke-width="2" stroke-linejoin="round"/>`;
  for (const [n, m] of R.refused_moves.entries()) {
    const i = T.findIndex((v) => v >= m.time), x = sx(m.time), y = sy(H.price_usd[i]);
    s += `<circle cx="${x}" cy="${y}" r="8" fill="${C.bad}" stroke="${C.bg}" stroke-width="2"/>` + line(x - 3, y - 3, x + 3, y + 3, "#fff", 2) + line(x - 3, y + 3, x + 3, y - 3, "#fff", 2) +
      rect(x - m.error.length * 3.6 - 6, n === 1 ? y - 34 : y + 15, m.error.length * 7.2 + 12, 19, { r: 4, fill: C.bg, op: 0.9 }) + t(x, n === 1 ? y - 20 : y + 29, m.error, { size: 11.5, anchor: "middle", mono: true });
  }
  s += rect(76, 418, 14, 10, { r: 2, fill: C.blue, op: 0.45 }) + t(98, 428, "curator range (inside bounds)", { size: 12, fill: C.ink2 }) +
    line(318, 423, 340, 423, C.ink, 2) + t(348, 428, "ETH price", { size: 12, fill: C.ink2 }) + `<circle cx="448" cy="423" r="6" fill="${C.bad}"/>` + t(462, 428, "move refused", { size: 12, fill: C.ink2 });
  save("replay-price", 1000, 448, "ETH price over 14 days with the curator range and three refused moves", s);
}

// 7. Replay: value of the four strategies
{
  const sy = (v) => 380 - ((v - 8800) / 1600) * 280;
  const set = [["Passive full range", H.nav_a, C.blue], ["Passive tight range", H.nav_b, C.orange], ["Curator inside bounds", H.nav_c, C.aqua], ["Curator, no bounds", H.nav_d, C.yellow]];
  let s = head("USD 10,000 in each of four strategies", "Vault value before gas. Same swaps as above. Passive tight range finished ahead of both curators.");
  for (let v = 8800; v <= 10400; v += 400) s += line(X0, sy(v), X1, sy(v)) + t(X0 - 10, sy(v) + 4, v.toLocaleString("en-US"), { size: 11.5, fill: C.mute, anchor: "end" });
  s += days(100, 380);
  for (const [, v, c] of set) s += `<path d="${path(v, sy)}" fill="none" stroke="${c}" stroke-width="2" stroke-linejoin="round"/>`;
  set.forEach(([name, v, c], i) => {
    const x = 76 + i * 226;
    s += line(x, 423, x + 20, 423, c, 3) + t(x + 28, 428, name, { size: 12, fill: C.ink2 }) + t(x + 28, 448, `ends ${Math.round(v.at(-1)).toLocaleString("en-US")}`, { size: 13, weight: 700 });
  });
  save("replay-value", 1000, 468, "Vault value over 14 days for four strategies", s);
}

// 8. Replay: receipts with and without bounds
{
  const sy = (v) => 150 - v * 6.2;
  let s = head("Receipts: bounded vs unbounded curator", "USD per decision. Above zero beat waiting; below zero lost to it. Worst day: 12.73 vs 25.17 (target of half: missed).");
  [["Inside the bounds", R.receipts.c, 32], ["No bounds", R.receipts.d, 508]].forEach(([title, list, x]) => {
    s += rect(x, 90, 460, 286) + t(x + 20, 118, title, { size: 15, weight: 700 });
    const y0 = 192, yy = (v) => y0 - v * 5;
    s += line(x + 20, y0, x + 440, y0, C.mute) + t(x + 22, y0 - 6, "0", { size: 11, fill: C.mute });
    list.forEach((r, i) => {
      const bx = x + 70 + i * 130, v = r.receipt_usd, h = Math.abs(v) * 5, up = v >= 0;
      const d = up ? `M${bx} ${y0}V${yy(v) + 4}q0-4 4-4h56q4 0 4 4V${y0}Z` : `M${bx} ${y0}V${y0 + h - 4}q0 4 4 4h56q4 0 4-4V${y0}Z`;
      s += `<path d="${d}" fill="${up ? C.blue : C.orange}"/>` + t(bx + 32, up ? yy(v) - 8 : y0 + h + 18, (up ? "+" : "") + v.toFixed(2), { anchor: "middle", weight: 700 }) +
        t(bx + 32, 364, `decision ${r.id}`, { size: 11.5, fill: C.mute, anchor: "middle" });
    });
  });
  save("replay-receipts", 1000, 398, "Decision receipts: inside bounds minus 12.73, plus 1.67, minus 7.79; no bounds minus 25.17, plus 8.68, minus 0.85", s);
}
console.log("wrote", fs.readdirSync("docs/images").filter((f) => f.endsWith(".svg")).join(" "));
