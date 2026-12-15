// Prints the listing payload of the plugin, as the awesome-copilot intake builds it.
// Usage: REPO=owner/name SHA=<commit> [REF=<tag>] node plugin-listing-payload.mjs
import fs from "node:fs";

function requireEnv(name) {
  const value = process.env[name];
  if (!value) {
    console.error(`plugin-listing-payload: ${name} is not set`);
    process.exit(1);
  }
  return value;
}

function buildSource() {
  const source = { source: "github", repo: requireEnv("REPO"), sha: requireEnv("SHA") };
  if (process.env.REF) {
    source.ref = process.env.REF;
  }
  return source;
}

function buildPayload(manifest) {
  const { name, version, description, author, license, keywords, repository } = manifest;
  return { name, version, description, author, license, keywords, repository, source: buildSource() };
}

const manifest = JSON.parse(fs.readFileSync("plugin.json", "utf8"));
process.stdout.write(`${JSON.stringify(buildPayload(manifest))}\n`);
