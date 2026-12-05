import {readFileSync, writeFileSync} from "node:fs";
import assert from "node:assert/strict";
import {createHash} from "node:crypto";

const file = path => new URL(path, import.meta.url);
const map = readFileSync(file("../Web/index.html"), "utf8");
const shell = readFileSync(file("ticket-page.html"), "utf8");
const form = shell.replace(/<!-- insert:(\w+) -->/g, (_, name) => {
  const start = `<!-- ticket:${name} -->`, end = `<!-- /ticket:${name} -->`;
  const parts = map.split(start);
  assert.equal(parts.length, 2, `Missing or repeated ${start}`);
  const fragment = parts[1].split(end);
  assert.equal(fragment.length, 2, `Missing or repeated ${end}`);
  return fragment[0].trim();
});
// Older map workers cache scripts by pathname, even when a new page asks for
// a versioned URL. Deliver the form and its matching renderer in one response.
let scriptHash;
const page = form.replace(/<!-- ticket-scripts -->([\s\S]*?)<!-- \/ticket-scripts -->/, (_, tags) => {
  const files = [...tags.matchAll(/<script src="([^"?]+)(?:\?[^"]*)?"><\/script>/g)];
  assert.ok(files.length && files.at(-1)[1] === "ticket/site.js");
  const script = files.map(([, path]) => readFileSync(file(`../Web/${path}`), "utf8")).join("\n;\n");
  assert.doesNotMatch(script, /<\/script\b/i);
  scriptHash = createHash("sha256").update(script).digest("base64");
  return `<script>${script}</script>`;
}).replace("TICKET_SCRIPT_HASH", () => {
  assert.ok(scriptHash);
  return `sha256-${scriptHash}`;
});
const output = file("../Web/ticket/index.html");
if (process.argv.includes("--check")) {
  assert.equal(readFileSync(output, "utf8"), page, "Regenerate the ticket page with node Scripts/build-ticket-page.mjs");
} else {
  writeFileSync(output, page);
}
