// Verify the Android map's installed and online paths against the actual APK.
// Run: node QA/check-cn-rail-android-fallback.cjs app-release.apk [Web]
const assert = require("node:assert/strict");
const {execFileSync} = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const apk = process.argv[2];
const web = path.resolve(process.argv[3] || path.join(__dirname, "../Web"));
const unpack = name => execFileSync("unzip", ["-p", apk, "assets/" + name], {maxBuffer: 8 * 1024 * 1024});
const reader = unpack("packed-rail.js").toString();
const index = JSON.parse(unpack("data/rail/detail/index.json"));
const manifest = JSON.parse(unpack("station-directory/rail-offline/packs.json"));
const publicRoot = "https://wongary.github.io/railway-atlas/data/rail/detail/";

async function run() {
  const [key, entry] = Object.entries(manifest.cells)
    .filter(([key, cell]) => index.cells[key] && cell.path.endsWith("/" + index.cells[key]))
    .sort((a, b) => a[1].bytes - b[1].bytes)[0];
  const [x, y] = key.split("/").map(Number);
  const rows = JSON.parse(fs.readFileSync(path.join(web, entry.path)));
  assert(rows.length > 0);
  for (const installed of [false, true]) {
    let downloads = 0;
    const sandbox = {
      URL, location: {hostname: "appassets.androidplatform.net"},
      RailOffline: {cell: async k => {assert.equal(k, key); return installed ? rows : null;}},
      loadJSON: async url => {
        if (url === "./data/rail/detail/index.json") return index;
        assert.equal(url, publicRoot + index.cells[key]);
        assert(!installed);
        downloads++;
        return JSON.parse(execFileSync("curl", ["--fail", "--silent", "--show-error", "--max-time", "16", url]));
      }
    };
    const tiles = vm.runInNewContext(reader + "\nPackedRail", sandbox);
    const tile = await tiles.tile({x, y, z: index.zoom});
    const layer = tile.layers.atlas_rail_detail;
    assert.equal(layer.length, rows.length);
    assert.equal(layer.feature(0).id, rows[0][0]);
    assert(layer.feature(0).loadGeometry()[0].length >= 2);
    assert.equal(downloads, installed ? 0 : 1);
    console.log(JSON.stringify({key, installed, downloads, ways: layer.length}));
  }
}
run().catch(error => {console.error(error); process.exitCode = 1;});
