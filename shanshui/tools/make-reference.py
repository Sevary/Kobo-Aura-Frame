#!/usr/bin/env python3
"""Builds the browser reference for the C port: a page that runs LingDong's generator the way ssi-render/render.mjs
does and prints the same trace as "shanshui trace".

    python tools/make-reference.py OUT.html [--index shan-shui-inf-LingDong/index.html]

Open OUT.html?seed=1&frames=3&step=200 from a local web server (a file:// page can't be scripted). The trace is in
the page and in window.TRACE; window.CHUNKS[id] holds each chunk's SVG text, for diffing against
"shanshui trace --dump ID". The generator is not in Git, so neither is the page it produces.
"""
import argparse
import re

TRACE = r"""
<script>
(function () {
  var q = {};
  location.search.slice(1).split("&").forEach(function (kv) { var p = kv.split("="); q[p[0]] = p[1]; });
  var frames = parseInt(q.frames || "3", 10), step = parseFloat(q.step || "200");
  var VH = 700, VW = Math.round((VH * 1024) / 758);
  var out = [], ids = 0;
  window.CHUNKS = [];
  function fnv(s) {
    var h = 0x811c9dc5;
    for (var i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 16777619) >>> 0; }
    return ("0000000" + h.toString(16)).slice(-8);
  }
  function seen(c) {
    if (c._id !== undefined) return;
    c._id = ids++;
    CHUNKS[c._id] = c.canv;
    var n = (c.canv.match(/<polyline|<text/g) || []).length;
    out.push("chunk " + c._id + " " + c.tag + " " + c.x + " " + c.y + " " + n + " " + c.canv.length + " " + fnv(c.canv));
  }
  // add() only uses push, unshift and splice: number the chunks in the order they are made.
  function hook(a) {
    a.push = function (c) { seen(c); return Array.prototype.push.call(this, c); };
    a.unshift = function (c) { seen(c); return Array.prototype.unshift.call(this, c); };
    a.splice = function (i, d, c) { if (c) seen(c); return Array.prototype.splice.apply(this, arguments); };
  }
  // render=1: also draw each frame as render.mjs builds it, in 1024x758 grey, and PUT it as js_NNNN.pgm.
  function draw(x, i) {
    chunkrender(x - 1600, x + VW + 600);
    var svg = '<svg xmlns="http://www.w3.org/2000/svg" width="' + VW + '" height="' + VH + '" viewBox="' + x + ' 0 ' +
      VW + ' ' + VH + '" preserveAspectRatio="none"><rect x="' + x + '" y="0" width="' + VW + '" height="' + VH +
      '" fill="#ffffff"/>' + MEM.canv + "</svg>";
    return new Promise(function (done) {
      var img = new Image();
      img.onload = function () {
        var cv = document.createElement("canvas");
        cv.width = 1024;
        cv.height = 758;
        var g = cv.getContext("2d");
        g.fillStyle = "#fff";
        g.fillRect(0, 0, 1024, 758);
        g.drawImage(img, 0, 0, 1024, 758);
        var d = g.getImageData(0, 0, 1024, 758).data;
        var head = "P5\n1024 758\n255\n", pgm = new Uint8Array(head.length + 1024 * 758);
        for (var k = 0; k < head.length; k++) pgm[k] = head.charCodeAt(k);
        for (var p = 0; p < 1024 * 758; p++)
          pgm[head.length + p] = Math.round(d[4 * p] * 0.299 + d[4 * p + 1] * 0.587 + d[4 * p + 2] * 0.114);
        var name = "js_" + ("000" + (i + 1)).slice(-4) + ".pgm";
        fetch("/" + name, { method: "PUT", body: pgm }).then(done);
      };
      img.src = URL.createObjectURL(new Blob([svg], { type: "image/svg+xml" }));
    });
  }
  hook(MEM.chunks);
  var i = 0;
  (function next() {
    if (i >= frames) {
      window.TRACE = out.join("\n") + "\n";
      document.getElementById("out").textContent = TRACE;
      return;
    }
    var x = Math.round(i * step);
    chunkloader(x, x + VW + 700);
    var vis = [];
    for (var k = 0; k < MEM.chunks.length; k++) {
      var c = MEM.chunks[k];
      if (x - 1600 - MEM.cwid < c.x && c.x < x + VW + 600 + MEM.cwid) vis.push(" " + c._id);
    }
    out.push("frame " + i + " " + x + " state " + Prng.s + " chunks" + vis.join(""));
    var drawn = q.render ? draw(x, i) : Promise.resolve();
    drawn.then(function () {
      MEM.chunks = MEM.chunks.filter(function (c) { return c.x > x - 3000; });
      hook(MEM.chunks);
      i++;
      next();
    });
  })();
})();
</script>
"""


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("out")
    ap.add_argument("--index", default="shan-shui-inf-LingDong/index.html")
    o = ap.parse_args()
    html = open(o.index, encoding="utf-8").read()
    cut = html.find('<script id="downloader">')
    if cut < 0:
        raise SystemExit("index.html layout changed: downloader script not found")
    scripts = re.findall(r"<script[^>]*>([\s\S]*?)</script>", html[:cut])
    page = ['<!doctype html><meta charset="utf-8"><title>Shan Shui reference</title>',
            '<body><pre id="out">running...</pre>']
    page += ["<script>" + s + "</script>" for s in scripts]
    page.append(TRACE)
    open(o.out, "w", encoding="utf-8", newline="\n").write("\n".join(page))
    print(f"wrote {o.out} ({len(scripts)} generator scripts)")


if __name__ == "__main__":
    main()
