// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import { instance } from "@viz-js/viz";
import fs from "node:fs";
import path from "node:path";

const out = process.argv[2], list = JSON.parse(fs.readFileSync(0, "utf8")), viz = await instance();
const dark = { "#111111": "#f2f2f2", "#0a58ca": "#7db4ff", "#666666": "#a8a8a8", "#8a4b00": "#ffc46b", "#ffffff": "#2a2a2c", "#9a9a9a": "#6e6e72", "#777777": "#98989d", "#fff4e0": "#3d3220", "#d9a441": "#a87a2a" };
// Colors become classes, so one picture works in light and dark.
const names = Object.fromEntries(Object.keys(dark).map((c, i) => [c, "c" + i]));
const css = (map) => Object.entries(names).map(([c, n]) => `.f-${n}{fill:${map(c)}}.s-${n}{stroke:${map(c)}}`).join("");
const style = `<style>text{font-family:-apple-system,Helvetica,Arial,sans-serif}${css((c) => c)}@media(prefers-color-scheme:dark){${css((c) => dark[c])}}</style>`;
const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;");

const changed = [], pages = [];
for (const m of list) {
  let svg = viz.renderString(m.dot, { format: "svg" }).replace(/^[\s\S]*?(?=<svg)/, "");
  svg = svg.replace(/<(\w+)((?:\s[^<>]*?)?)(\/?)>/g, (all, tag, attrs, end) => {
    const cls = [];
    attrs = attrs.replace(/\s(fill|stroke)="(#[0-9a-f]{6})"/g, (a, k, c) => (names[c] ? (cls.push(`${k[0]}-${names[c]}`), "") : a));
    if (!cls.length) return all;
    if (!/\sfill=/.test(attrs) && !cls.some((c) => c[0] === "f")) attrs += ' fill="none"';
    return `<${tag}${attrs} class="${cls.join(" ")}"${end}>`;
  });
  svg = svg.replace(/<title>[\s\S]*?<\/title>/g, "").replace(/(<svg[^>]*>)/, `$1\n<title>${esc(m.title)}</title>${style}`);
  for (const [ext, text] of [["dot", m.dot], ["svg", svg]]) {
    const f = path.join(out, `${m.id}.${ext}`), old = fs.existsSync(f) ? fs.readFileSync(f, "utf8") : null;
    if (old !== text) { fs.writeFileSync(f, text); if (ext === "dot") changed.push(old === null ? `${m.id} (new)` : m.id); }
  }
  pages.push({ ...m, svg });
}
const keep = new Set(list.map((m) => m.id));
for (const f of fs.readdirSync(out)) if (/\.(dot|svg)$/.test(f) && !keep.has(f.replace(/\.\w+$/, ""))) { fs.unlinkSync(path.join(out, f)); if (f.endsWith(".dot")) changed.push(f.replace(".dot", " (removed)")); }

fs.writeFileSync(path.join(out, "index.html"), `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>State machines</title>
<style>:root{color-scheme:light dark}body{margin:0;font:15px/1.5 -apple-system,Helvetica,Arial,sans-serif;background:light-dark(#f5f5f7,#1c1c1e);color:light-dark(#111,#f2f2f2)}
main{max-width:1200px;margin:auto;padding:32px 24px}h1{margin:0 0 4px;font-size:26px}h2{margin:0;font-size:19px}p{margin:2px 0 12px;color:light-dark(#555,#a8a8a8)}
nav{display:flex;flex-wrap:wrap;gap:6px 16px;margin:16px 0 28px}a{color:light-dark(#0a58ca,#7db4ff)}section{margin:0 0 44px;scroll-margin-top:16px}.g{overflow:auto}.g svg{max-width:100%;height:auto}</style>
<main><h1>State machines</h1><p>Drawn from the rules the app runs. A filled dot marks the first state. Amber states run something while they last. A dashed box stands for several states. Blue is the event, gray the condition, and arrows what happens.</p>
<nav>${pages.map((m) => `<a href="#${m.id}">${esc(m.title)}</a>`).join("")}</nav>
${pages.map((m) => `<section id="${m.id}"><h2>${esc(m.title)}</h2><p>${esc(m.about)} ${m.states} states, ${m.rules} rules.</p><div class="g">${m.svg}</div></section>`).join("\n")}</main></html>\n`);
console.log(changed.length ? `Changed: ${changed.join(", ")}` : "No graph changed.");
