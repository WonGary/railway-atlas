// Local, curated transit marks. Text stays in the page if an asset cannot load.
(() => {
  const normalize = value => String(value).normalize("NFKC").replace(/[–—]/g, "-")
    .trim().replace(/\s+/gu, " ").toLowerCase();
  let pending;
  const lookup = () => pending ??= fetch("./data/operator-marks.json")
    .then(response => {
      if (!response.ok) throw new Error("mark index");
      return response.json();
    }).then(rows => {
      const index = new Map();
      for (const row of rows) {
        if (!/^[a-z0-9-]+$/.test(row.id) || !row.png.startsWith("iVBORw0KGgo") ||
            !Number.isFinite(row.width / row.height) || row.width <= 0 || row.height <= 0) continue;
        for (const name of row.aliases) index.set(normalize(name), row);
      }
      return index;
    }).catch(() => { pending = null; return new Map(); });

  function mark(parent, name) {
    if (!parent || !name || typeof name !== "string") return parent;
    const names = name.split(/[;；]/).map(normalize).filter(Boolean);
    if (!names.length) return parent;
    const hook = document.createElement("span");
    hook.className = "operator-marks";
    hook.setAttribute("aria-hidden", "true");
    parent.prepend(hook);
    lookup().then(index => {
      const seen = new Set();
      for (const alias of names) {
        const row = index.get(alias);
        if (!row || seen.has(row.id)) continue;
        seen.add(row.id);
        const img = document.createElement("img");
        img.alt = "";
        img.dataset.mark = row.id;
        img.title = row.aliases[0];
        img.width = Math.max(24, Math.min(48, Math.round(18 * row.width / row.height)));
        img.height = 24;
        img.addEventListener("error", () => img.remove(), { once:true });
        img.src = "data:image/png;base64," + row.png;
        hook.append(img);
      }
      if (!seen.size) hook.remove();
    });
    return parent;
  }
  globalThis.OperatorMarks = Object.freeze({ mark });
})();
