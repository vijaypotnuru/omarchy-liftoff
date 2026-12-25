.pragma library

// Snap layouts: what there is to choose from, and how a workspace gets to look like one.
// Pure geometry, as in Layout.js.
//
// A layout is columns, each with its share of the width, all cut into as many rows. Its
// spots are in shares of the workspace, in reading order. `who` has a window for each spot,
// or "" for none yet.

var LAYOUTS = [
  { name: "halves", cols: [1 / 2, 1 / 2], rows: 1 },
  { name: "wide", cols: [2 / 3, 1 / 3], rows: 1 },
  { name: "thirds", cols: [1 / 3, 1 / 3, 1 / 3], rows: 1 },
  { name: "quarters", cols: [1 / 2, 1 / 2], rows: 2 }
]

function sum(l) { return l.reduce(function(a, b) { return a + b }, 0) }
function spots(l) {
  var out = []
  for (var r = 0; r < l.rows; r++) for (var c = 0; c < l.cols.length; c++) out.push({ c: c, r: r, x: sum(l.cols.slice(0, c)), y: r / l.rows, w: l.cols[c], h: 1 / l.rows })
  return out
}
// The spot at u, v, both from 0 to 1. Beside the layout, the nearest one.
function at(l, u, v) {
  var c = 0, r = Math.max(0, Math.min(l.rows - 1, Math.floor(v * l.rows)))
  while (c < l.cols.length - 1 && u >= sum(l.cols.slice(0, c + 1))) c++
  return r * l.cols.length + c
}

function hull(l) {
  var by = function(f, k) { return f.apply(null, l.map(function(s) { return s[k] })) }
  return { c0: by(Math.min, "c"), c1: by(Math.max, "c"), r0: by(Math.min, "r"), r1: by(Math.max, "r") }
}
// The spot to fill after these, or -1. One beside them comes before one across a gap: room can
// only stay empty along the edges, in the middle the windows next to it would take it.
function next(l, who) {
  var S = spots(l), best = -1, least = Infinity
  S.forEach(function(s, i) {
    if (who[i]) return
    var b = hull(S.filter(function(t, j) { return j === i || who[j] })), holes = (b.c1 - b.c0 + 1) * (b.r1 - b.r0 + 1) - who.filter(Boolean).length
    if (holes < least) { least = holes; best = i }
  })
  return best
}

// How to get there, for Hyprland's dwindle layout. That cuts a tile in two for every window
// that comes, so this says which one to cut, on which side the window goes, and what share the
// tile keeps. Taken through all the steps, `all` are the workspace, whatever it was before.
//   rest    windows there without a spot: they take those left over, and any more than that
//           share the last one
//   area    how large the workspace is
//   steps   [{ id, onto, side: "r" or "d", keeps }]
//   free    the shares of the workspace that stay empty: { l, t, r, b }
//   at      where each window ends up, in shares of the workspace
function arrange(l, who, rest, area) {
  var S = spots(l), put = who.slice(), more = [], last = "", steps = [], at = {}, all = []
  rest.forEach(function(id) {
    var i = next(l, put)
    if (i < 0) more.push(id)
    else { put[i] = id; last = id }
  })
  if (!last) last = put.filter(Boolean).pop()
  var b = hull(S.filter(function(s, i) { return put[i] })), cols = []
  var free = { l: sum(l.cols.slice(0, b.c0)), t: b.r0 / l.rows, r: sum(l.cols.slice(b.c1 + 1)), b: (l.rows - 1 - b.r1) / l.rows }
  for (var c = b.c0; c <= b.c1; c++) {
    var ids = put.filter(function(id, i) { return id && S[i].c === c })
    if (ids.length) cols.push({ w: l.cols[c], ids: ids })
  }
  var wide = cols.map(function(q) { return q.w }), W = 1 - free.l - free.r, H = 1 - free.t - free.b
  // The columns first, each cut off what is right of the one before.
  cols.forEach(function(q, i) { if (i) steps.push({ id: q.ids[0], onto: cols[i - 1].ids[0], side: "r", keeps: wide[i - 1] / sum(wide.slice(i - 1)) }) })
  cols.forEach(function(q, i) {
    var n = q.ids.length
    q.ids.forEach(function(id, j) {
      all.push(id)
      at[id] = { x: free.l + W * sum(wide.slice(0, i)) / sum(wide), y: free.t + H * j / n, w: W * q.w / sum(wide), h: H / n }
      if (j) steps.push({ id: id, onto: q.ids[j - 1], side: "d", keeps: 1 / (n - j + 1) })
    })
  })
  more.forEach(function(id) {
    var t = at[last], across = t.w * area.w > t.h * area.h
    if (across) t.w /= 2; else t.h /= 2
    at[id] = { x: t.x + (across ? t.w : 0), y: t.y + (across ? 0 : t.h), w: t.w, h: t.h }
    steps.push({ id: id, onto: last, side: across ? "r" : "d", keeps: 1 / 2 })
    all.push(id)
    last = id
  })
  return { all: all, steps: steps, free: free, at: at }
}

// Without preserve_split Hyprland cuts every tile across its longer side, whatever it was
// told. Is that how this layout is cut, on a workspace of this size?
function holds(l, area) {
  for (var c = 0; c < l.cols.length - 1; c++) if (area.w * sum(l.cols.slice(c)) < area.h) return false
  return l.rows === 1 || l.cols.every(function(w) { return area.h > area.w * w })
}

// A spot on the screen, with the gaps Hyprland leaves: whole ones around, half ones between.
function box(s, f, gap) {
  var x = f.x + s.x * f.w, y = f.y + s.y * f.h, l = s.x < 0.001 ? gap : gap / 2, t = s.y < 0.001 ? gap : gap / 2
  return { x: x + l, y: y + t, w: s.w * f.w - l - (s.x + s.w > 0.999 ? gap : gap / 2), h: s.h * f.h - t - (s.y + s.h > 0.999 ? gap : gap / 2) }
}
