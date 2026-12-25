const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
require("../Web/station-directory/major/major.js");

const pack = JSON.parse(fs.readFileSync(path.join(__dirname, "../Web/station-directory/major/fr.json")));
const day = "20261224";
const calendarIndex = pack.dates.indexOf(day);
assert.ok(calendarIndex >= 0, "the French plan contains the requested operating day");
const rows = pack.runs.filter(row => row[5] === "86075" && pack.days[row[1]][calendarIndex] === "1");
assert.equal(rows.length, 1, "86075 resolves to one dated SNCF plan");
const run = rows[0];
const pattern = pack.patterns[run[2]];
const boarding = pattern.findIndex(id => pack.stations[pack.platforms[id][1]][0] === "Beaulieu-sur-Mer");
assert.ok(boarding >= 0);
const trip = MajorRail.journey(pack, run[0], day, pack.platforms[pattern[boarding]][0]);
assert.equal(trip.serviceDate,"2026-12-24");
assert.equal(trip.timeZone, "Europe/Paris");
assert.equal(trip.train, "86075");
assert.equal(trip.stops.length, 23);
assert.equal(trip.stops[boarding].station, "Beaulieu-sur-Mer");
assert.equal(trip.destination, "Menton");
assert.ok(Number.isInteger(trip.stops[boarding].departure));
assert.ok(Number.isInteger(trip.stops.at(-1).arrival));

assert.throws(() => MajorRail.journey(pack, "missing-trip", day, pack.platforms[pattern[boarding]][0]), /快照未收录/);
assert.throws(() => MajorRail.journey(pack, run[0], day, "missing-stop"), /本站没有/);

const nl = JSON.parse(fs.readFileSync(path.join(__dirname, "../Web/station-directory/major/nl.json")));
const nlDay = nl.dates.indexOf(day);
const dutch = nl.runs.find(row => row[5] === "8121" && nl.days[row[1]][nlDay] === "1" &&
  nl.stations[nl.platforms[nl.patterns[row[2]][0]][1]][0] === "Amsterdam Centraal");
assert.ok(dutch, "Dutch GTFS contains its dated Sprinter 8121 run");
const dutchPath = nl.patterns[dutch[2]];
const dutchTrip = MajorRail.journey(nl, dutch[0], day, nl.platforms[dutchPath[0]][0]);
assert.equal(dutchTrip.serviceDate,"2026-12-24");
assert.equal(dutchTrip.timeZone, "Europe/Amsterdam");
assert.equal(dutchTrip.stops.at(-1).station, "Hoofddorp");
assert.equal(dutchTrip.stops.at(-1).arrival, 418);
assert.equal(dutchTrip.stops[1].arrival, 400);
assert.equal(dutchTrip.stops[1].departure, 400);

const passengerStops = trip.stops.slice(boarding);
const points = passengerStops.map(stop => stop.coordinate);
const withBends = [points[0]];
for (let i = 1; i < points.length; i++) {
  const a = points[i - 1], b = points[i];
  const distance = 111195 * Math.hypot(b[0] - a[0],
    (b[1] - a[1]) * Math.cos((a[0] + b[0]) * Math.PI / 360));
  const steps = Math.ceil(distance / 900);
  for (let k = 1; k <= steps; k++) {
    const fraction = k / steps;
    withBends.push([
      a[0] + (b[0] - a[0]) * fraction + 0.00016 * Math.sin(Math.PI * fraction),
      a[1] + (b[1] - a[1]) * fraction
    ]);
  }
}
const match = MajorRail.matchedRoute({parts: [withBends]}, passengerStops);
assert.ok(match, "a continuous ordered rail line matches every boarded stop");
assert.equal(match.legs.length, passengerStops.length - 1);
assert.ok(match.maxStationOffsetMetres < 25);
const backwards = MajorRail.matchedRoute({parts: [withBends.slice().reverse()]}, passengerStops);
assert.ok(backwards?.reversed, "the matcher accepts a verified reverse-direction route");
const displaced = withBends.map(([lat, lon]) => [lat + 0.05, lon]);
assert.equal(MajorRail.matchedRoute({parts: [displaced]}, passengerStops), null);
assert.equal(MajorRail.matchedRoute({parts: passengerStops.slice(1).map((stop, i) =>
  [points[i], stop.coordinate])}, passengerStops), null);

console.log(JSON.stringify({
  providers: [pack.provider, nl.provider], edition: pack.version, date: trip.serviceDate, train: trip.train,
  stations: trip.stops.length, boarding: trip.stops[boarding].station, destination: trip.destination,
  dutchRun: { train:dutchTrip.train, stations:dutchTrip.stops.length, timezone:dutchTrip.timeZone },
  selectedLegs: match.legs.length, maximumStopOffsetMetres: match.maxStationOffsetMetres,
  reverseDirection: backwards.reversed, displacedParallelTrackRejected: true, splitLegsRejected: true
}, null, 2));

// A 25:05 service on the 24th departs on the 25th. A later call at
// the same platform must be selected by its ordinal, not by the name.
const midnight={provider:"nl",version:"20261223",dates:["20261224"],days:["1"],
 stations:{A:["A",52,5],B:["B",52.1,5.1],C:["C",52.2,5.2]},
 platforms:[["pA","A"],["pB","B"],["pC","C"]],patterns:[[0,1,0,2]],
 runs:[["late",0,0,[90300,90900,91500,-1],"S","99","C","NS","","x",null,[-1,90840,91440,92040],"Europe/Amsterdam"]]};
const last=MajorRail.journey(midnight,"late","20261224","pA",2);
assert.equal(last.serviceDate,"2026-12-25");
assert.equal(last.stops[0].departure,65);
assert.equal(last.boarding,2);
assert.equal(last.version,"2026-12-23");
assert.throws(()=>MajorRail.journey(midnight,"late","20261224","pA"),/多次/);
assert.throws(()=>MajorRail.journey(midnight,"late","20261224","pA",1),/本站没有/);
assert.throws(()=>MajorRail.journey({...midnight,runs:[midnight.runs[0].slice(0,11)]},"late","20261224","pA",0),/缺少完整到达时刻/);
assert.throws(()=>MajorRail.journey({...midnight,runs:[...midnight.runs,...midnight.runs]},"late","20261224","pA",0),/多个时刻版本/);
console.log("PASS ISO date, 25:05 first call, repeated platform, invalid stop, old feed and duplicate runs.");
const A=[43,7],B=[43,7.01],C=[43,7.02],D=[43,7.03];
const parts=[[B,A],[B,C],[D,C]];
assert.deepEqual(MajorRail.orderedParts(parts,[10,11,12]),[[A,B,C,D]]);
assert.deepEqual(MajorRail.orderedParts(parts,[10,11,15]),[[A,B,C],[D,C]]);
assert.deepEqual(MajorRail.orderedParts([[A,B],[[43,7.010001],C]],[10,11]).length,2);
assert.deepEqual(MajorRail.orderedParts(parts,[10,11,11]),[]);
assert.deepEqual(MajorRail.orderedParts(parts,[10,12,11]),[]);
assert.deepEqual(MajorRail.orderedParts(parts.slice(0,2),[1]),[]);
assert.deepEqual(parts,[[B,A],[B,C],[D,C]]);
assert(MajorRail.sameTrack(match,backwards));
assert(!MajorRail.sameTrack(match,{legs:match.legs.map(p=>p.map(([a,b])=>[a+0.00001,b]))}));
console.log("PASS ordered members, exact joins, missing positions, parallel track distinction and duplicate routes.");
const termini=[{coordinate:[43.7,7.30]},{coordinate:[43.7,7.32]}];
const forks=[43.704,43.696].map(y=>[termini[0].coordinate,[y,7.31],termini[1].coordinate]);
for(const parts of [forks,forks.slice().reverse()]){
  assert.equal(MajorRail.matchedRoute({parts,positions:[10,12]},termini),null);
}
assert.ok(MajorRail.matchedRoute({parts:[forks[0],forks[0]],positions:[10,12]},termini));
console.log("PASS two distinct branches with identical endpoints rejected in both orders.");
