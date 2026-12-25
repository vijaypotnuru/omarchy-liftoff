import { readFileSync } from "node:fs"
import test from "node:test"
import assert from "node:assert/strict"
const load = (f, names) => new Function(readFileSync(new URL(`../lib/${f}`, import.meta.url), "utf8").replace(".pragma library", "") + `;return {${names}}`)()
const M = load("Motion.js", "spring,rubber,unrubber,releaseOpens,landing,stop,TRAVEL")
const L = load("Layout.js", "compute,names,nearest,nest,without,insert,grid,stops,row,small,DOWN,FOOT")
const area = { x: 0, y: 35, w: 1600, h: 1005 }
const win = (id, ws, x, w) => ({ id, ws, x, y: 12, w, h: 981 })
const wins = [win("a", 1, 12, 781), win("b", 1, 807, 781), win("c", 2, 12, 1576), win("d", 5, 12, 781), win("e", 5, 807, 781), win("f", 6, 12, 1576)]
const at = (view, p, cur = 5, extra = {}) => L.compute({ view, p, cur, look: cur, area, ids: [1, 2, 5, 6], wins, ...extra })
const near = (a, b, m) => assert.ok(Math.abs(a - b) < 1e-6, `${m}: ${a} vs ${b}`)

for (const view of ["grid", "strip", "spread"]) {
  test(`${view}: at rest the desktop is exactly the desktop`, () => {
    const o = at(view, 0)
    for (const w of wins.filter(w => w.ws === 5)) {
      const r = o["w" + w.id]
      near(r.x, w.x, "x"); near(r.y, 35 + w.y, "y"); near(r.k, 1, "k"); near(r.o, 1, "o")
    }
  })
  test(`${view}: nothing overlaps or leaves the screen when open`, () => {
    const o = at(view, 1), rs = wins.map(w => o["w" + w.id])
    for (const r of rs) assert.ok(r.x >= 0 && r.y >= 35 && r.x + r.nw * r.k <= 1600 && r.y + r.nh * r.k <= 1040 - 60, JSON.stringify(r))
    rs.forEach((a, i) => rs.slice(i + 1).forEach(b => assert.ok(a.x + a.nw * a.k <= b.x + .01 || b.x + b.nw * b.k <= a.x + .01 || a.y + a.nh * a.k <= b.y + .01 || b.y + b.nh * b.k <= a.y + .01)))
  })
  test(`${view}: one workspace, many workspaces, no windows`, () => {
    for (const ids of [[5], [...Array(14)].map((_, i) => i + 1)]) for (const p of [0, .5, 1, 1.05]) {
      const o = L.compute({ view, p, cur: 5, look: 5, area, ids, wins: ids.length > 1 ? wins : [] })
      for (const k in o) for (const q in o[k]) assert.ok(Number.isFinite(o[k][q]), `${k}.${q}`)
    }
  })
}
test("grid: where you land does not change what is on screen", () => {
  const a = at("grid", 1, 5), b = at("grid", 1, 1)
  for (const k in a) for (const q in a[k]) near(a[k][q], b[k][q], k + q)
})
test("spring settles without overshooting, at any frame rate", () => {
  for (const dt of [1 / 60, 1 / 120, 1 / 240, .034]) {
    let x = -1, v = M.landing(40, 1, 18), t = 0
    while (Math.abs(x) > .001 && t < 2) { [x, v] = M.spring(x, v, 18, dt); t += dt; assert.ok(x <= 1e-9, `overshoot ${x}`) }
    assert.ok(t < .6, `slow ${t}`)
  }
})
test("the edge gives, and grabbing it again does not jump", () => {
  assert.ok(M.rubber(1.6) < 1.09 && M.rubber(1.2) > 1)
  for (const x of [0, .3, 1, 1.1, 1.5]) near(M.unrubber(M.rubber(x)), x, "round trip")
})
test("real swipes from the trackpad trial do what was meant", () => {
  // [px at release, px/ms at release, should open]
  for (const [y, v, open] of [[243, 5.93, 1], [462, 11.56, 1], [410, 4.75, 1], [192, 6, 1], [248, 4.54, 1], [201, 0, 1], [-27, 0, 0], [114, .2, 1]])
    assert.equal(M.releaseOpens(M.rubber(y / M.TRAVEL.medium), v * 1000 / M.TRAVEL.medium), !!open, `${y}px at ${v}`)
})
test("names", () => {
  const n = L.names([{ id: 1, cls: "foot", title: "soma · One" }, { id: 2, cls: "foot", title: "soma · Two · B" }, { id: 3, cls: "foot", title: "vim - x.c" }, { id: 4, cls: "chrome", title: "Docs - Google Chrome" }, { id: 5, cls: "x", title: "" }])
  assert.deepEqual(n, { 1: "One", 2: "Two · B", 3: "vim - x.c", 4: "Docs", 5: "x" })
  const m = L.names([{ id: 1, cls: "x", title: "Notifications / X" }, { id: 2, cls: "c", title: "me/repo: What it is - Google Chrome" }, { id: 3, cls: "f", title: "ssh: a b" }])
  assert.deepEqual([m[1], m[2], m[3]], ["Notifications", "me/repo", "ssh: a b"])
})
test("arrow keys", () => {
  const o = at("grid", 1), r = Object.fromEntries(wins.map(w => [w.id, o["w" + w.id]]))
  assert.equal(L.nearest(r, "a", 1, 0), "b"); assert.equal(L.nearest(r, "a", -1, 0), null)
})

test("a new workspace between others renumbers as few as it can", () => {
  const at = (used, prev, next, cur = 1) => L.insert(used, prev, next, cur)
  assert.deepEqual(at([1, 2, 3], 3, Infinity), { at: 4, moves: [] })
  assert.deepEqual(at([1, 2, 5], 2, 5), { at: 3, moves: [] })
  assert.deepEqual(at([1, 2, 3, 6], 1, 2), { at: 2, moves: [[3, 4], [2, 3]] })
  assert.deepEqual(at([1, 2], 0, 1), { at: 1, moves: [[2, 3], [1, 2]] })
  assert.deepEqual(at([2, 9, 10], 10, Infinity), { at: 10, moves: [[9, 8], [10, 9]] })
  assert.deepEqual(at([11, 12, 1], 11, 12, 12), { at: 12, moves: [[12, 13]] })
  assert.equal(at([1, 2, 3, 4, 5, 6, 7, 8, 9, 10], 3, 4), null)
  for (const used of [[1, 3, 4, 7, 10], [2, 3, 8, 9, 10], [4, 5, 6, 7, 8, 9, 10]]) for (let i = 0; i <= used.length; i++) {
    const r = at(used, used[i - 1] ?? 0, used[i] ?? Infinity), now = new Set(used)
    for (const [a, b] of r.moves) { assert.ok(now.delete(a)); assert.ok(!now.has(b)); now.add(b) }
    assert.ok(!now.has(r.at) && r.at >= 1 && r.at <= 10); assert.equal([...now].filter(n => n < r.at).length, i)
  }
})

const many = n => [...Array(n)].map((_, i) => i + 1)
test("grid: at rest the desktop is the desktop, however far it was scrolled", () => {
  for (const pan of [0, 300]) {
    const o = L.compute({ view: "grid", p: 0, cur: 5, look: 5, area, ids: many(9), wins, pan })
    for (const w of wins.filter(w => w.ws === 5)) { near(o["w" + w.id].x, w.x, "x"); near(o["w" + w.id].y, 35 + w.y, "y"); near(o["w" + w.id].k, 1, "k") }
  }
})
test("grid: two rows at most, scrolled only when it does not fit, and every end in reach", () => {
  for (const area of [{ x: 0, y: 35, w: 1600, h: 1005 }, { x: 0, y: 26, w: 3440, h: 1414 }, { x: 0, y: 26, w: 1080, h: 1894 }]) for (let n = 1; n <= 10; n++) {
    const G = L.grid(area, n), at = pan => L.compute({ view: "grid", p: 1, cur: 1, look: 1, area, ids: many(n), wins: [], pan }), a = at(0), b = at(G.max)
    const all = o => Object.entries(o).filter(([k, r]) => k !== "ghost" && r.o).map(([, r]) => r)
    assert.ok(new Set(all(a).map(r => Math.round(r.y))).size <= 2, "rows"); assert.equal(G.max > 0, G.cols > 3, `${n} scroll`)
    assert.ok(Math.min(...all(a).map(r => r.x)) >= area.x); assert.ok(Math.max(...all(b).map(r => r.x + r.nw * r.k)) <= area.x + area.w + .01)
    for (const r of all(a)) assert.ok(r.y >= area.y + 25 && r.y + r.nh * r.k <= area.y + area.h - 60, `${n} height`)
    if (n < 10) { near(a.plus.nw, a.p1.nw * a.p1.k, "width"); near(a.plus.nh, a.p1.nh * a.p1.k, "height") }
  }
})
test("grid: the first six are all in sight, and stay put as more come", () => {
  const at = n => L.compute({ view: "grid", p: 1, cur: 1, look: 1, area, ids: many(n), wins: [], pan: 0 })
  const six = at(6), ten = at(10)
  for (let i = 1; i <= 6; i++) { near(six["p" + i].x, ten["p" + i].x, "x"); near(six["p" + i].y, ten["p" + i].y, "y"); assert.ok(six["p" + i].x + six["p" + i].nw * six["p" + i].k < 1600) }
  assert.ok(six.plus.x < 1600 && six.plus.x + six.plus.nw > 1600, "the + peeks in")
  near(ten.p7.y, ten.p1.y, "7 is top"); near(ten.p8.y, ten.p4.y, "8 is under it"); near(ten.p8.x, ten.p7.x, "8 is under it")
  const seven = at(7); near(seven.plus.x, seven.p7.x, "the + is under 7"); near(seven.plus.y, seven.p4.y, "the + is under 7")
})
test("ten workspaces leave no room for a +", () => {
  for (const view of ["grid", "strip"]) assert.equal(L.compute({ view, p: 1, cur: 1, look: 1, area, ids: [...Array(10)].map((_, i) => i + 1), wins: [] }).plus.o, 0)
})
test("nest: the side of the tile you are nearest to", () => {
  const a = { id: "a", x: 12, y: 10, w: 1000, h: 500 }, b = { id: "b", x: 1026, y: 10, w: 500, h: 900 }
  const at = (x, y, any = true, was) => { const s = L.nest([a, b], x, y, any, was); return s && s.onto + s.side }
  assert.equal(at(100, 260), "al"); assert.equal(at(900, 260), "ar"); assert.equal(at(512, 40), "au"); assert.equal(at(512, 480), "ad")
  assert.equal(at(1040, 460), "bl"); assert.equal(at(1276, 880), "bd")
  assert.equal(at(-50, 260), "al", "outside: the nearest"); assert.equal(at(1500, 1000).slice(0, 1), "b")
  assert.equal(at(500, 20, false), "al", "wide: only left and right"); assert.equal(at(1030, 800, false), "bd", "tall: only up and down")
  assert.equal(at(502, 262), "al"); assert.equal(at(502, 262, true, { onto: "a", side: "d" }), "ad", "holds on in the middle"); assert.equal(at(100, 260, true, { onto: "a", side: "r" }), "al")
  assert.deepEqual({ ...L.nest([a], 900, 260, true) }, { onto: "a", side: "r", x: 512, y: 10, w: 500, h: 500 })
  assert.deepEqual({ ...L.nest([a], 512, 480, true) }, { onto: "a", side: "d", x: 12, y: 260, w: 1000, h: 250 })
  assert.equal(L.nest([], 5, 5, true), null)
})
test("without: what it was split from gets the room", () => {
  const T = (id, x, y, w, h) => ({ id, x, y, w, h }), go = (l, id) => Object.fromEntries(Object.entries(L.without(l, id)).map(([k, r]) => [k, [r.x, r.y, r.w, r.h].map(Math.round)]))
  assert.deepEqual(go([T("a", 0, 0, 495, 600), T("b", 505, 0, 495, 600)], "a"), { b: [0, 0, 1000, 600] })
  const three = [T("a", 0, 0, 495, 600), T("b", 505, 0, 495, 295), T("c", 505, 305, 495, 295)]
  assert.deepEqual(go(three, "a"), { b: [0, 0, 1000, 295], c: [0, 305, 1000, 295] })
  assert.deepEqual(go(three, "b"), { a: [0, 0, 495, 600], c: [505, 0, 495, 600] })
  const row = [T("a", 0, 0, 500, 300), T("b", 500, 0, 250, 300), T("c", 750, 0, 250, 300)]
  assert.deepEqual(go(row, "c"), { a: [0, 0, 500, 300], b: [500, 0, 500, 300] }); assert.deepEqual(go(row, "a"), { b: [0, 0, 500, 300], c: [500, 0, 500, 300] })
  const four = [T("a", 0, 0, 500, 300), T("b", 500, 0, 500, 300), T("c", 0, 300, 500, 300), T("d", 500, 300, 500, 300)]
  assert.deepEqual(go(four, "a"), { b: [500, 0, 500, 300], c: [0, 0, 500, 600], d: [500, 300, 500, 300] })
  assert.deepEqual(go([T("a", 0, 0, 500, 300)], "a"), {})
  const s = L.nest([three[1], three[2]], 980, 150, true, null, L.without(three, "a")); assert.deepEqual([s.onto, s.side, ...[s.x, s.y, s.w, s.h].map(Math.round)], ["b", "r", 500, 0, 500, 295])
  assert.equal(L.nest([T("b", 0, 0, 200, 600)], 190, 300, false, null, { b: T("b", 0, 0, 1000, 600) }).side, "r", "the long side is that of then")
})
test("sideways: let go, it stops at a column; thrown, at the next one", () => {
  for (const f of [area, { x: 0, y: 26, w: 3440, h: 1414 }, { x: 0, y: 26, w: 1080, h: 1894 }]) for (const n of [6, 7, 9]) {
    const R = L.grid(f, n), s = L.stops(R)
    assert.equal(s[0], 0); assert.equal(s.at(-1), R.max)
    s.slice(1).forEach((x, i) => { if (s.length > 2) assert.ok(x - s[i] >= R.step * 0.29 && x - s[i] <= R.step * 1.31, `gaps ${s} of ${R.step}`) })
  }
  const s = [0, 400, 800, 1200]
  assert.equal(M.stop(s, 150, 0, 0.12), 0); assert.equal(M.stop(s, 250, 0, 0.12), 400)
  assert.equal(M.stop(s, 20, 500, 0.12), 400); assert.equal(M.stop(s, 790, -500, 0.12), 400); assert.equal(M.stop(s, 400, 400, 0), 800)
  assert.equal(M.stop(s, 100, 6000, 0.12), 800, "a hard one goes further"); assert.equal(M.stop(s, 1230, 900, 0.12), 1200); assert.equal(M.stop(s, -30, -900, 0.12), 0)
})

// Minimized windows are on no workspace: they stand in a row along the bottom.
const down = (n, w = 1100, h = 734) => many(n).map(i => ({ id: `m${i}`, ws: L.DOWN, x: 364, y: 173, w, h }))
const screens = [area, { x: 0, y: 26, w: 1920, h: 1054 }, { x: 0, y: 26, w: 3440, h: 1414 }, { x: 0, y: 26, w: 1080, h: 1894 }, { x: 0, y: 26, w: 1280, h: 694 }]
const right = r => r.x + r.nw * r.k, foot = r => r.y + r.nh * r.k
for (const view of ["grid", "strip", "spread"]) {
  test(`${view}: minimized windows have a row of their own, clear of everything else`, () => {
    for (const f of screens) for (const n of [1, 3, 6, 10]) for (const count of [1, 4, 25]) {
      const low = down(count), ids = many(n), one = { id: "a", ws: 1, x: 12, y: 12, w: f.w - 24, h: f.h - 24 }, says = `${f.w}x${f.h}, ${n} workspaces, ${count} minimized`
      const o = L.compute({ view, p: 1, cur: 1, look: 1, area: f, ids, wins: [one, ...low], pan: 0 }), tiles = low.map(w => o["w" + w.id])
      assert.equal(o.row.o, 1, says)
      assert.ok(o.row.x >= f.x && right(o.row) <= f.x + f.w && foot(o.row) <= f.y + f.h - L.FOOT, `on the screen, above the search line: ${says}`)
      for (const t of tiles) assert.ok(t.o === 1 && t.k > 0 && t.x >= o.row.x && t.y >= o.row.y && right(t) <= right(o.row) + .01 && foot(t) <= foot(o.row) + .01, `inside the row: ${says}`)
      tiles.slice(1).forEach((t, i) => assert.ok(t.x > right(tiles[i]), `side by side: ${says}`))
      for (const r of [o.wa, o.plus, ...ids.map(i => o["p" + i])]) if (r.o) assert.ok(r.nh * r.k > 0 && foot(r) <= o.row.y - 26 + .01, `room for the label under the rest: ${says}`)
    }
  })
  test(`${view}: on the desktop there is no row, and nothing else has moved for it`, () => {
    const low = down(3), o = at(view, 0, 5, { wins: [...wins, ...low] })
    for (const k of ["row", ...low.map(w => "w" + w.id)]) assert.equal(o[k].o, 0, k)
    for (const w of wins.filter(w => w.ws === 5)) { const r = o["w" + w.id]; near(r.x, w.x, "x"); near(r.y, 35 + w.y, "y"); near(r.k, 1, "k") }
  })
  test(`${view}: with nothing minimized there is no row`, () => {
    for (const p of [0, .5, 1]) assert.equal(at(view, p).row.o, 0)
  })
}
test("minimized: scrolling goes by the same grid as the drawing", () => {
  for (const f of screens) for (const n of [2, 6, 9]) {
    const all = down(2), G = L.grid(f, n, L.row(f, all).room), o = L.compute({ view: "grid", p: 1, cur: 1, look: 1, area: f, ids: many(n), wins: all, pan: 0 })
    near(o.p1.x, G.x, "x"); near(o.p1.y, G.y, "y"); near(o.p1.k, G.s, "k")
  }
  assert.equal(L.row(area, wins).room, 0)
  assert.deepEqual({ ...L.grid(area, 4, 0) }, { ...L.grid(area, 4) })
})
test("minimized: how large they are", () => {
  const f = screens[1], k = (list, id) => L.compute({ view: "grid", p: 1, cur: 1, look: 1, area: f, ids: [1], wins: list, pan: 0 })["w" + id].k
  near(k(down(3), "m1"), L.small(f, { w: 1100, h: 734 }), "as large as one alone while there is room")
  assert.ok(k(down(25), "m1") < k(down(3), "m1"), "many get smaller")
  assert.equal(k(down(1, 40, 30), "m1"), 1, "a tiny one is never blown up")
  assert.ok(3000 * k(down(1, 3000, 200), "m1") < f.w * 0.12, "a wide one does not take the row")
  assert.equal(L.row(f, down(1)).room, L.row(f, down(25)).room, "one more moves nothing but the row")
})
test("minimized: the arrow keys reach the row, and go along it", () => {
  const low = down(3), o = at("grid", 1, 5, { wins: [...wins, ...low] }), r = Object.fromEntries([...wins, ...low].map(w => [w.id, o["w" + w.id]]))
  assert.equal(L.nearest(r, "m1", 1, 0), "m2"); assert.equal(L.nearest(r, "m3", 1, 0), null)
  assert.ok(["m1", "m2", "m3"].includes(L.nearest(r, "d", 0, 1))); assert.ok(!L.nearest(r, "m2", 0, -1).startsWith("m"))
})
