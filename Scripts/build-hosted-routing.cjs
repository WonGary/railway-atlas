// Co-locate the two small lookup tables with the manifest that Pages already serves.
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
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
const hint = {edition:index.edition, numbers:Object.keys(index.lookup), sections};
fs.writeFileSync(output, script + marker + JSON.stringify(hint) + ";\n");
