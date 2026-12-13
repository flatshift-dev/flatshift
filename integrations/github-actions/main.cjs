const { spawnSync } = require("child_process");
const fs = require("fs");
const path = require("path");

const env = { ...process.env };
for (const [name, value] of Object.entries(process.env)) {
  if (name.startsWith("INPUT_")) {
    delete env[name];
    if (name !== "INPUT_GITHUB-TOKEN") env[name.replace(/[- ]/g, "_")] = value.trim();
  }
}
try {
  const event = JSON.parse(fs.readFileSync(process.env.GITHUB_EVENT_PATH || "", "utf8"));
  env.DEFAULT_BRANCH = (event.repository && event.repository.default_branch) || "";
} catch {
  env.DEFAULT_BRANCH = "";
}
const run = spawnSync("bash", [path.join(__dirname, "setup.sh")], { env, stdio: "inherit" });
process.exitCode = run.status === null ? 1 : run.status;
