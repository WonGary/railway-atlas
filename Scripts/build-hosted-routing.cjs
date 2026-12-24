// Pages serves the verified sections in its existing routing manifest. An imported
// timetable can then reconstruct its itinerary without a download after selection.
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const {createHash} = require("node:crypto");
const assert = require("node:assert/strict");
const directory = path.resolve(__dirname, "../Web/station-directory");
const manifestFile = path.join(directory, "paths/manifest.js");
const output = process.argv[2] || manifestFile;
const marker = "\nglobalThis.atlasHostedRouting=";
const script = fs.readFileSync(manifestFile, "utf8").split(marker)[0].trimEnd();
const manifest = vm.runInNewContext(script + ";atlasPathManifest");
const index = JSON.parse(fs.readFileSync(path.join(directory, "paths/index.json")));
const sections = JSON.parse(fs.readFileSync(path.join(directory, "sections/index.json")));
assert.equal(manifest.edition,index.edition);
assert.equal(sections.edition,index.edition);
assert.deepEqual(Object.entries(manifest.groups).sort(),Object.entries(index.groups).sort());
const buckets = {};
for (const file of new Set(Object.values(sections.files))) {
  const content = fs.readFileSync(path.join(directory, "sections", file));
  const hash = createHash("sha256").update(content).digest("hex").slice(0, 12);
  assert.ok(file.endsWith(`-${hash}.json`), `Section content changed: ${file}`);
  buckets[file] = JSON.parse(content);
}
for (const [title, file] of Object.entries(sections.files)) {
  assert.ok(buckets[file][title]?.edges.length, `Missing geometry for ${title}`);
}
const hint = {edition:index.edition, numbers:Object.keys(index.lookup), sections, buckets};
const {buildStationHints} = require("./build-hosted-stations.cjs");
// A single output argument retains the historical manifest-only export.
// A second output argument requests the extra Pages files in that directory.
const hostedRoot = process.argv[2] ? process.argv[3] : directory;
const stationHints = hostedRoot ? buildStationHints(directory, hostedRoot) : null;
fs.writeFileSync(output, script + marker + JSON.stringify(hint) + ";\n" +
  (stationHints ? "globalThis.atlasStationHints=" + JSON.stringify(stationHints) + ";\n" : ""));
