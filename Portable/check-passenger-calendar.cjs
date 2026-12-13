const assert = require("node:assert/strict");
const fs = require("node:fs"), path = require("node:path"), vm = require("node:vm");
const web = path.join(__dirname,"../Web");
const calendar = vm.runInNewContext(fs.readFileSync(path.join(web,"dated-calendar.js"),"utf8") + "\nDatedCalendar;");
const header = "62000K165201,K1649,240614",
  standard = `${header}\n甲,,23:55\n乙,8,2\n丙,10`;
const make = csv => calendar.indexEdition(csv, "", {bulletins:[]}, "2024-04-10", "2024-06-15");
const find = (query, day="2024-06-15", from="乙", to="丙", hour="00:05") =>
  query(day,["K1649"],from,to,hour);
const match = find(make(standard));
assert.equal(match.length,1);
assert.equal(match[0].origin,"2024-06-14");
assert.equal(JSON.stringify(match[0].calls),JSON.stringify([["乙",null,5],["丙",15,null]]));
assert.equal(find(make(standard),"2024-06-16").length,0);
assert.equal(find(make(standard),undefined,"丙","乙","").length,0);
assert.equal(find(make(standard),undefined,"乙","丙","00:04").length,0);
assert.equal(find(make(standard+"\n\n"+standard)).length,1);
assert.equal(find(make(standard+"\n\n"+standard.replace("丙,10","丙,12"))).length,2);
assert.equal(find(make(standard.replace("240614","!240614"))).length,0);
const twice=make(standard.replace("丙,10","乙,7,1\n丙,2"));
assert.equal(find(twice).length,1);
assert.equal(find(twice,undefined,"乙","丙","").length,0);
const loop=make(`${header}\n甲站,,23:50\n乙站,8,2\n甲　站,6,2\n乙  站,8`);
assert.equal(calendar.stationKey("青  岛北"),"青岛北");
assert.equal(calendar.stationKey("New York"),"New York");
assert.equal(loop("2024-06-14",["K1649"],"甲站","乙站","23:50").length,0);
assert.equal(loop("2024-06-14",["K1649"],"甲站","乙  站","23:50")[0].calls.length,4);
const after=loop("2024-06-15",["K1649"],"甲站","乙站","00:08");
assert.equal(after[0].origin,"2024-06-14");
assert.equal(after[0].calls[0][0],"甲　站");
assert.equal(loop("2024-06-14",["K1649"],"甲站","甲站","23:50")[0].calls.length,3);
assert.equal(loop("2024-06-15",["K1649"],"甲站","","",true)[0].calls.length,4);
const library=vm.runInNewContext(fs.readFileSync(path.join(web,"library.js"),"utf8")+"\nRailLibrary;",{
  StationCatalog:{day:(day,n)=>new Date(Date.parse(day+"T00:00:00Z")+n*86400000).toISOString().slice(0,10)},
  parseMinutes:v=>Number(v.slice(0,2))*60+Number(v.slice(3))
});
const calls=["甲站","乙站","甲　站","乙  站"].map((station,i)=>({station,departure:[1430,1435,1448,null][i],arrival:[null,1434,1446,1456][i]}));
const hint={train:"K1649",serviceDate:"2024-06-14",stops:calls,selectedSection:[0,3]};
const ride={train:"K1649",date:"2024-06-14",from:"甲站",to:"乙站",departure:"23:50"};
assert.deepEqual(Array.from(library.boardingRange(ride,hint)),[0,3]);
assert.equal(library.boardingRange(ride,{...hint,selectedSection:undefined}),null);
assert.deepEqual(Array.from(library.boardingRange({...ride,to:"甲站"},{...hint,selectedSection:[0,2]})),[0,2]);
assert.deepEqual(Array.from(library.boardingRange({...ride,date:"2024-06-15",departure:"00:08"},{...hint,selectedSection:[2,3]})),[2,3]);
assert.equal(library.boardingRange(ride,{...hint,selectedSection:[3,0]}),null);
const catalog = vm.runInNewContext(fs.readFileSync(path.join(web,"station-directory/catalog.js"),"utf8") + "\nStationCatalog;");
const stationNames = ["甲站","乙站","甲　站","乙  站"];
const directory = catalog.national({
  names: stationNames, lines: [], calendars: [["20240614"]], edition: "2024-06-14",
  trains: [["K1649",0,[[0,null,600],[1,650,652],[2,700,702],[3,750,null]],"test-trip"]]
});
const visits = directory.board("甲站","2024-06-14");
assert.deepEqual(Array.from(visits, row => row.index), [0,2]);
assert.deepEqual(Array.from(directory.board("甲　站","2024-06-14"), row => row.index), [0,2]);
assert.equal(catalog.resolve("甲　站", directory),"甲站");
assert.equal(visits[1].detail().stops[2][0],"甲　站");
assert.deepEqual(Array.from(catalog.stopLabels([...stationNames,"New York"])),
  ["甲站（第 1 次）","乙站（第 1 次）","甲站（第 2 次）","乙站（第 2 次）","New York"]);
const original = {number:"K1649",from:"甲站",to:"乙站",arr:"始发",dep:"10:00"};
assert.deepEqual(Array.from(visits.filter(row => catalog.matchesReference(row, original)), row => row.index), [0]);
const later = {...original, arr:"11:40", dep:"11:42"};
assert.deepEqual(Array.from(visits.filter(row => catalog.matchesReference(row, later)), row => row.index), [2]);
console.log("PASS passenger calendar: midnight across edition change, aliases, ticket time, direction, exception, duplicates, conflicting timetables and repeated station.");
