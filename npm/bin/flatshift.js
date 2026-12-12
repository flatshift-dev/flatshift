#!/usr/bin/env node
const { version } = require("../package.json");

const arg = process.argv[2];
if (arg === "--version" || arg === "-V") {
  console.log(`flatshift ${version}`);
} else {
  console.log(`flatshift is coming soon.
  https://flatshift.dev
  https://github.com/flatshift-dev/flatshift`);
}
