.pragma library

// Where everything goes. Pure geometry: no QML, no Hyprland.
//
// in:  { view, p, cur, look, pan, area: {x,y,w,h}, ids: [workspace ids],
//        wins: [{ id, ws, x, y, w, h }] }   window rects are relative to area
// out: { "p<ws>", "w<win>", plus, ghost, row } -> { x, y, k, nw, nh, o }
//      x,y on screen, k scale, nw,nh unscaled size, o opacity
//
// p is 0 on the desktop and 1 in the overview.

function lerp(a, b, t) { return a + (b - a) * t }
function clamp(x, a, b) { return Math.min(b, Math.max(a, x)) }
function mix(a, b, t) {
  var ao = a.o === undefined ? 1 : a.o, bo = b.o === undefined ? 1 : b.o
  return { x: lerp(a.x, b.x, t), y: lerp(a.y, b.y, t), k: lerp(a.k, b.k, t), o: clamp(lerp(ao, bo, t), 0, 1) }
}

// Equal travel gives equal relative zoom, so pulling back has an even speed.
function zoom(p, s) { return Math.abs(s - 1) < 0.001 ? p : (Math.pow(s, p) - 1) / (s - 1) }

var FOOT = 66 // room for the search line
var TOP = 42  // and for the row of numbers

// Minimized windows are on no workspace. They stand in a row along the bottom, the same
// in every view, and there is none without them.
var DOWN = -2  // their `ws`; for something held, -1 is the +
var LABEL = 26 // room above the row for what it says
function tall(f) { return clamp(f.h * 0.09, 48, 120) }
// How large one is in there: never larger than life, and a wide one does not take it all.
function small(f, w) { return Math.min(1, tall(f) / w.h, 2 * tall(f) / w.w) }
// `room` is what the row takes from the rest. It does not go by how many there are, they
// get smaller instead: one more moves nothing but the row.
function row(f, wins) {
  var low = wins.filter(function(w) { return w.ws === DOWN }), pad = 8, h = tall(f) + 2 * pad, at = {}
  var W = f.w - 2 * Math.min(36, f.w * 0.035) - 2 * pad, g = Math.min(12, W / (4 * low.length)), gaps = g * Math.max(0, low.length - 1)
  var wide = low.reduce(function(a, w) { return a + w.w * small(f, w) }, 0), z = Math.min(1, (W - gaps) / wide)
  var box = { x: f.x + (f.w - wide * z - gaps) / 2 - pad, y: f.y + f.h - FOOT - 4 - h, w: wide * z + gaps + 2 * pad, h: h }
  low.reduce(function(x, w) {
    var k = small(f, w) * z
    at[w.id] = { x: x, y: box.y + (h - w.h * k) / 2, k: k }
    return x + w.w * k + g
  }, box.x + pad)
  return { room: low.length ? LABEL + h + 12 : 0, box: box, at: at }
}

var MOST = 10 // workspaces on a monitor; after that there is no + to offer
function cells(n) { return n < MOST ? n + 1 : n }

// At most two rows, so everything stays large enough to tell apart. After three
// over three it goes on to the right, filling one column after the other, so the
// first six stay where they are and no hole is left; it is scrolled sideways, by up
// to max, with what follows peeking in.
function spot(G, i) {
  var c = Math.min(3, G.cols)
  return i < 6 ? { c: i % c, r: Math.floor(i / c) } : { c: 3 + Math.floor((i - 6) / 2), r: i % 2 }
}
function grid(f, n, room) {
  var pad = Math.min(36, f.w * 0.035), g = Math.min(26, f.w * 0.025), lab = 30, m = cells(n), W = f.w - 2 * pad, H = f.h - TOP - pad * 0.7 - FOOT - (room || 0)
  var fit = function(c, r) { return Math.min((W - g * (c - 1)) / c / f.w, ((H - g * (r - 1)) / r - lab) / f.h) }
  var c = m > 6 ? Math.ceil(m / 2) : Math.ceil(m / 2), r = m > 1 ? 2 : 1
  if (m <= 3 && fit(m, 1) >= fit(c, r)) { c = m; r = 1 }
  // One or two workspaces would barely shrink otherwise.
  var s = Math.min(fit(c, r), 0.62)
  if (c > 3) s = Math.max(s, Math.min((W - g * 3) / 3.3 / f.w, fit(1, 2)))
  var w = f.w * s, h = f.h * s, tw = c * w + (c - 1) * g, th = r * (h + lab) + (r - 1) * g
  return { s: s, w: w, h: h, cols: c, step: w + g, down: h + lab + g, view: W, max: Math.max(0, tw - W),
    x: f.x + pad + Math.max(0, (W - tw) / 2), y: f.y + TOP + pad * 0.7 + (H - th) / 2 + lab }
}
// Where a grid wider than the screen comes to rest: with a column in the middle, or at an end.
function stops(R) {
  var o = [0]
  for (var c = 0; c < R.cols; c++) {
    var x = c * R.step + R.w / 2 - R.view / 2
    if (x > R.step * 0.3 && x < R.max - R.step * 0.3) o.push(x)
  }
  if (R.max > 0) o.push(R.max)
  return o
}

function compute(d) {
  var f = d.area, n = d.ids, p = d.p, cur = d.cur, out = {}, over = {}, home = {}, s = 1
  var pad = Math.min(36, f.w * 0.035), low = row(f, d.wins)
  var A = { x: f.x + pad, y: f.y + TOP + pad * 0.7, w: f.w - 2 * pad, h: f.h - TOP - pad * 0.7 - FOOT - low.room }
  out.plus = { x: 0, y: 0, k: 1, nw: 0, nh: 0, o: 0 }
  out.ghost = { x: 0, y: 0, k: 1, nw: 0, nh: 0, o: 0 }

  if (d.view === "grid") {
    var G = grid(f, n.length, low.room)
    var cell = function(i) { return { x: G.x - (d.pan || 0) + spot(G, i).c * G.step, y: G.y + spot(G, i).r * G.down, k: G.s } }
    s = G.s
    n.forEach(function(id, i) { over[id] = cell(i) })
    var o = over[cur]
    n.forEach(function(id) { home[id] = { x: f.x + (over[id].x - o.x) / s, y: f.y + (over[id].y - o.y) / s, k: 1 } })
    if (n.length < MOST) { var e = cell(n.length); out.plus = { x: e.x, y: e.y, k: 1, nw: G.w, nh: G.h, o: 1 } }
  } else if (d.view === "strip") {
    var sg = Math.min(16, f.w * 0.02), slab = 28, m = n.length, more = cells(m) - m
    var w1 = Math.min(clamp(f.h * 0.15, 40, 140) * f.w / f.h, (A.w - sg * m) / (m + more)), k1 = w1 / f.w, h1 = f.h * k1, p1 = w1 * more
    var sx = A.x + (A.w - m * (w1 + sg) - p1) / 2, sy = f.y + TOP + 12 + slab, top = sy + h1 + 22 + slab, bh = f.y + f.h - FOOT - low.room - top
    s = Math.min(bh / f.h, A.w / f.w)
    var big = { x: f.x + (f.w - f.w * s) / 2, y: top + (bh - f.h * s) / 2, k: s }
    n.forEach(function(id, i) {
      var t = { x: sx + i * (w1 + sg), y: sy, k: k1 }
      if (id === d.look) {
        over[id] = big
        out.ghost = { x: t.x, y: t.y, k: 1, nw: w1, nh: h1, o: 1 }
      } else over[id] = t
      home[id] = id === cur ? { x: f.x, y: f.y, k: 1 }
        : id === d.look ? { x: big.x, y: big.y, k: big.k, o: 0 }
        : { x: t.x, y: t.y - (top - f.y) * 0.6, k: t.k, o: 0 }
    })
    out.plus = { x: sx + m * (w1 + sg), y: sy, k: 1, nw: p1, nh: h1, o: more }
  } else {
    n.forEach(function(id) {
      home[id] = { x: f.x, y: f.y, k: 1, o: id === cur ? 1 : 0 }
      over[id] = { x: f.x, y: f.y, k: 1, o: 0 }
    })
  }

  var u = zoom(p, s)
  n.forEach(function(id) {
    var q = mix(home[id], over[id], u)
    q.nw = f.w; q.nh = f.h
    out["p" + id] = q
  })

  // The row comes up from under the edge of the screen as the desktop lifts away.
  var up = clamp((p - 0.25) / 0.5, 0, 1), sink = (1 - p) * (f.y + f.h - low.box.y + LABEL)
  out.row = { x: low.box.x, y: low.box.y + sink, k: 1, nw: low.box.w, nh: low.box.h, o: low.room ? up : 0 }

  var S = d.view === "spread" ? spread(d, A) : null
  d.wins.forEach(function(w) {
    var q = out["p" + w.ws], r, t = low.at[w.id]
    if (t) out["w" + w.id] = { x: t.x, y: t.y + sink, k: t.k, nw: w.w, nh: w.h, o: up }
    if (!q) return
    if (S) {
      var to = S[w.id], mine = w.ws === cur, cx = f.x + f.w / 2, cy = f.y + f.h / 2
      var from = mine ? { x: f.x + w.x, y: f.y + w.y, k: 1 }
        : { x: cx + (to.x - cx) * 1.18, y: cy + (to.y - cy) * 1.18, k: to.k * 1.18 }
      r = mix(from, to, mine ? zoom(p, to.k) : p)
      r.o = mine ? 1 : clamp((p - 0.25) / 0.5, 0, 1)
    } else r = { x: q.x + w.x * q.k, y: q.y + w.y * q.k, k: q.k, o: q.o }
    r.nw = w.w; r.nh = w.h
    out["w" + w.id] = r
  })
  return out
}

// Every window as large as it can be, in rows, in workspace order.
function spread(d, A) {
  var S = {}, g = Math.min(28, d.area.w * 0.025), lab = 34
  var order = d.wins.filter(function(w) { return d.ids.indexOf(w.ws) !== -1 })
    .slice().sort(function(a, b) { return a.ws - b.ws || a.x - b.x || a.y - b.y })
  if (!order.length) return S
  var asp = order.map(function(w) { return w.w / w.h }), total = asp.reduce(function(a, b) { return a + b }, 0)
  var best = { h: 0, rows: [] }
  for (var r = 1; r <= order.length; r++) {
    var rows = [], i = 0, rem = total
    for (var k = 0; k < r && i < asp.length; k++) {
      var goal = rem / (r - k), row = [], z = 0
      while (i < asp.length && (!row.length || k === r - 1 || z + asp[i] / 2 <= goal)) { z += asp[i]; row.push(i++) }
      rows.push({ row: row, s: z })
      rem -= z
    }
    var h = Math.min.apply(null, [(A.h - g * (rows.length - 1)) / rows.length - lab]
      .concat(rows.map(function(x) { return (A.w - g * (x.row.length - 1)) / x.s })))
    if (h > best.h) best = { h: h, rows: rows }
  }
  best.h = Math.min(best.h, A.h * 0.62)
  var y = A.y + (A.h - best.rows.length * (best.h + lab) - (best.rows.length - 1) * g) / 2
  best.rows.forEach(function(q) {
    var x = A.x + (A.w - q.s * best.h - g * (q.row.length - 1)) / 2
    q.row.forEach(function(j) {
      S[order[j].id] = { x: x, y: y, k: best.h / order[j].h }
      x += asp[j] * best.h + g
    })
    y += best.h + lab + g
  })
  return S
}

// A number for a new workspace between two others (0 and Infinity at the ends),
// and which ones have to make room: as few as possible, and in an order in which
// every number is free by the time it is needed. Omarchy gives a monitor ten.
function insert(used, prev, next, cur) {
  var lo = Math.floor((cur - 1) / 10) * 10 + 1, hi = lo + 9, n, moves = []
  var free = function(i) { return used.indexOf(i) === -1 }
  for (n = Math.max(prev + 1, lo); n < next && n <= hi; n++) if (free(n)) return { at: n, moves: moves }
  for (n = next; n <= hi; n++) if (free(n)) {
    for (; n > next; n--) moves.push([n - 1, n])
    return { at: next, moves: moves }
  }
  for (n = prev; n >= lo; n--) if (free(n)) {
    for (; n < prev; n++) moves.push([n + 1, n])
    return { at: prev, moves: moves }
  }
  return null
}

// Dropped at x, y among these tiles: which one it shares with, the side of it that
// it takes, and that half. The nearest edge decides, as a share of the tile, so the
// diagonals divide it in four; was, the answer before, holds on a little longer.
// Unless any, a tile is only ever split across its longer side. after has the tiles
// as they will be by then, if that is not where they are.
function nest(tiles, x, y, any, was, after) {
  var best = null, bd = Infinity
  tiles.forEach(function(t) {
    var dx = Math.max(t.x - x, 0, x - t.x - t.w), dy = Math.max(t.y - y, 0, y - t.y - t.h), d = dx * dx + dy * dy
    if (d < bd) { bd = d; best = t }
  })
  if (!best) return null
  var t = best, u = clamp((x - t.x) / t.w, 0, 1), v = clamp((y - t.y) / t.h, 0, 1), far = { l: u, r: 1 - u, u: v, d: 1 - v }, side = ""
  if (was && was.onto === t.id) far[was.side] -= 0.05
  t = after && after[t.id] || t
  ;(any ? ["l", "r", "u", "d"] : t.w > t.h ? ["l", "r"] : ["u", "d"]).forEach(function(s) { if (!side || far[s] < far[side]) side = s })
  var across = side === "l" || side === "r", w = across ? t.w / 2 : t.w, h = across ? t.h : t.h / 2
  return { onto: best.id, side: side, x: t.x + (side === "r" ? w : 0), y: t.y + (side === "d" ? h : 0), w: w, h: h }
}

// The tiles once one of them is taken out: what it was split from gets the room.
// Hyprland does not say how it split them, so that is worked out from where they
// are: halved again and again, at the gap nearest the middle.
function without(tiles, id) {
  var out = {}
  var hull = function(l) {
    var x = Math.min.apply(null, l.map(function(t) { return t.x })), y = Math.min.apply(null, l.map(function(t) { return t.y }))
    return { x: x, y: y, w: Math.max.apply(null, l.map(function(t) { return t.x + t.w })) - x, h: Math.max.apply(null, l.map(function(t) { return t.y + t.h })) - y }
  }
  var halves = function(l, b) {
    var best = null
    ;[["x", "w"], ["y", "h"]].forEach(function(a) {
      l.forEach(function(t) {
        var at = t[a[0]], first = l.filter(function(q) { return q[a[0]] + q[a[1]] <= at + 1 }), rest = l.filter(function(q) { return q[a[0]] >= at - 1 })
        if (!first.length || first.length + rest.length !== l.length) return
        // Of two just as good, the one across the longer side.
        var off = Math.abs((at - b[a[0]]) / b[a[1]] - 0.5) + (b[a[1]] < Math.max(b.w, b.h) ? 0.02 : 0)
        if (!best || off < best.off) best = { off: off, parts: [first, rest] }
      })
    })
    return best && best.parts
  }
  tiles.forEach(function(t) { if (t.id !== id) out[t.id] = { x: t.x, y: t.y, w: t.w, h: t.h } })
  for (var l = tiles; l.length > 1;) {
    var b = hull(l), two = halves(l, b)
    if (!two) return out
    var has = two[0].some(function(t) { return t.id === id }) ? 0 : 1, other = two[1 - has]
    if (two[has].length === 1) {
      var o = hull(other), kx = b.w / o.w, ky = b.h / o.h
      other.forEach(function(t) { out[t.id] = { x: b.x + (t.x - o.x) * kx, y: b.y + (t.y - o.y) * ky, w: t.w * kx, h: t.h * ky } })
      return out
    }
    l = two[has]
  }
  return out
}

// Titles in a set often repeat a leading "app · ". Shown side by side that is
// noise, so a lead shared by two or more windows of one app is dropped, and so
// is a browser's name off the end.
function names(wins) {
  var leads = {}
  wins.forEach(function(w) {
    var m = /^(.{1,24}?) [·|—–-] ./.exec(w.title)
    if (m) { var k = w.cls + "\n" + m[1]; leads[k] = (leads[k] || 0) + 1 }
  })
  var out = {}
  wins.forEach(function(w) {
    var t = w.title, m = /^(.{1,24}?) [·|—–-] (?=.)/.exec(t)
    if (m && leads[w.cls + "\n" + m[1]] > 1) t = t.slice(m[0].length)
    t = t.replace(/ [—–-] (Google Chrome|Chromium|Brave|Mozilla Firefox|Firefox|Vivaldi|Microsoft Edge)$/, "")
    t = t.replace(/ \/ X$/, "").replace(/^([\w.-]+\/[\w.-]+): .+$/, "$1")
    out[w.id] = t.trim() || w.cls
  })
  return out
}

// The nearest item in a direction, for the arrow keys.
function nearest(rects, from, dx, dy) {
  var c = rects[from], best = null, bd = Infinity
  if (!c) return null
  var mx = c.x + c.nw * c.k / 2, my = c.y + c.nh * c.k / 2
  for (var id in rects) {
    if (id === from) continue
    var r = rects[id], x = r.x + r.nw * r.k / 2 - mx, y = r.y + r.nh * r.k / 2 - my
    var along = x * dx + y * dy, across = Math.abs(x * dy) + Math.abs(y * dx)
    if (along < 8 || (dx && across > along)) continue
    if (along + across * 2 < bd) { bd = along + across * 2; best = id }
  }
  return best
}
