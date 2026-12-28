// Offline consistency checks for either a public or a full local checkout.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const {sources, records} = require('./world.json');
const data = require('./catalog.json');
const marks = new Map(data.map(row => [row.id,row]));
const rows = new Map(records.map(row => [row.id,row]));
assert.equal(rows.size,records.length);
assert.equal(marks.size,data.length);
const full = fs.existsSync(path.join(__dirname,'logos/crsr.png'));
for (const m of data) {
  const file = path.join(__dirname,'logos',m.id + '.png');
  assert.equal(fs.existsSync(file), full || m.included, m.id);
  if (m.included || full) {
    assert.equal(crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex'),m.sha256);
  }
  if (m.included && m.sourceTerms.startsWith('CC BY')) assert(m.attribution && m.licenseURL);
}
for (const r of records) {
  assert(r.name && sources[r.type] && r.id.startsWith(r.type+'.'));
  assert(r.marks.every(k => marks.has(k)),r.id);
  assert(/^([A-Z]{2})(\/[A-Z]{2})*$/.test(r.country));
  for (const url of [r.link,r.file].filter(Boolean)) assert.equal(new URL(url).protocol,'https:');
}
for (const [type,total] of Object.entries({metro:235,tram:484,country:150,osm:1088})) {
  const group=records.filter(r=>r.type===type);
  assert.equal(group.length,total);
  if(type==='metro') assert(group.every(r=>r.marks.length));
}
assert.deepEqual(rows.get('tram.4.8').marks.slice(0,1),['sylr']);
assert.deepEqual(rows.get('tram.4.6').marks.slice(0,1),['newcastle']);
assert.equal(marks.get('crsr').included,false);
for(const id of [4129878,13507033])assert.deepEqual(rows.get('osm.relation/'+id).marks,['nc','crsr']);
assert.equal(records.filter(r=>r.type==='osm' && r.marks.includes('crsr')).length,2);
console.log('PASS',records.length,'records,',marks.size,'marks,',full?'full':'public');
