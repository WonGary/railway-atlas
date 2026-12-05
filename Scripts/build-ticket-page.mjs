import {readFileSync, writeFileSync} from "node:fs";
import assert from "node:assert/strict";

const file = path => new URL(path, import.meta.url);
const map = readFileSync(file("../Web/index.html"), "utf8");
const shell = readFileSync(file("ticket-page.html"), "utf8");
const page = shell.replace(/<!-- insert:(\w+) -->/g, (_, name) => {
  const start = `<!-- ticket:${name} -->`, end = `<!-- /ticket:${name} -->`;
  const parts = map.split(start);
  assert.equal(parts.length, 2, `Missing or repeated ${start}`);
  const fragment = parts[1].split(end);
  assert.equal(fragment.length, 2, `Missing or repeated ${end}`);
  return fragment[0].trim();
});
const output = file("../Web/ticket/index.html");
if (process.argv.includes("--check")) {
  assert.equal(readFileSync(output, "utf8"), page, "Regenerate the ticket page with node Scripts/build-ticket-page.mjs");
} else {
  writeFileSync(output, page);
}
