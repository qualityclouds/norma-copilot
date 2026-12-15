// Runs the awesome-copilot listing validation on a payload, with the public submission policy.
// Usage: node validate-listing-payload.mjs <awesome-copilot-checkout> '<payload-json>'
import path from "node:path";
import { pathToFileURL } from "node:url";

const [checkout, payloadJson] = process.argv.slice(2);
if (!checkout || !payloadJson) {
  console.error("usage: validate-listing-payload.mjs <awesome-copilot-checkout> '<payload-json>'");
  process.exit(1);
}

const modulePath = path.resolve(checkout, ".github/scripts/external-plugins/external-plugin-validation.mjs");
const { validateExternalPlugin } = await import(pathToFileURL(modulePath).href);
const result = validateExternalPlugin(JSON.parse(payloadJson), 0, { policy: "publicSubmission" });

result.warnings.forEach((warning) => console.warn(`warning: ${warning}`));
result.errors.forEach((error) => console.error(`error: ${error}`));
process.exit(result.errors.length > 0 ? 1 : 0);
