// Tiny slippy-map renderer: OpenStreetMap tiles around the car plus a marker in the car's paint colour.
// No dependencies, no build step; tiles load from the server allowed in the CSP and are cached by
// WebView2's HTTP cache. Dark theme inverts the tiles with a CSS filter (see .map in style.css).
(function () {
  const TILE = 256;
  const tileUrl = (z, x, y) => `https://tile.openstreetmap.org/${z}/${x}/${y}.png`;

  function project(lat, lon, z) {
    const n = 2 ** z;
    const rad = (lat * Math.PI) / 180;
    return {
      x: ((lon + 180) / 360) * n,
      y: ((1 - Math.log(Math.tan(rad) + 1 / Math.cos(rad)) / Math.PI) / 2) * n,
    };
  }

  /**
   * @param {HTMLElement} box   positioned container with a fixed size
   * @param {{lat:number, lon:number, zoom:number, color:string}} o
   */
  window.drawMap = function (box, o) {
    const w = box.clientWidth || 380;
    const h = box.clientHeight || 220;
    const z = o.zoom;
    const n = 2 ** z;
    const c = project(o.lat, o.lon, z);
    box.replaceChildren();

    const x0 = Math.floor(c.x - w / 2 / TILE);
    const x1 = Math.floor(c.x + w / 2 / TILE);
    const y0 = Math.max(0, Math.floor(c.y - h / 2 / TILE));
    const y1 = Math.min(n - 1, Math.floor(c.y + h / 2 / TILE));

    for (let ty = y0; ty <= y1; ty++) {
      for (let tx = x0; tx <= x1; tx++) {
        const img = document.createElement("img");
        img.className = "tile";
        img.alt = "";
        img.draggable = false;
        img.width = TILE;
        img.height = TILE;
        img.style.left = `${Math.round((tx - c.x) * TILE + w / 2)}px`;
        img.style.top = `${Math.round((ty - c.y) * TILE + h / 2)}px`;
        img.src = tileUrl(z, ((tx % n) + n) % n, ty);
        box.append(img);
      }
    }

    const marker = document.createElement("div");
    marker.className = "marker";
    marker.style.background = o.color;
    box.append(marker);

    const attr = document.createElement("div");
    attr.className = "attribution";
    attr.textContent = "© OpenStreetMap contributors";
    box.append(attr);
  };
})();
