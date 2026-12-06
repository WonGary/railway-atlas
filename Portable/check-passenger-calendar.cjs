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
assert.equal(find(make(standard.replace("丙,10","乙,7,1\n丙,2"))).length,0);
console.log("PASS passenger calendar: midnight across edition change, aliases, ticket time, direction, exception, duplicates, conflicting timetables and repeated station.");
