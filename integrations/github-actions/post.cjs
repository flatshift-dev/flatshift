const { spawnSync } = require("child_process");
const fs = require("fs");

const path = require("path");

const binary = process.env.STATE_binary;
const shims = process.env.STATE_shims;
const resolve = (name) => {
  for (const dir of (process.env.PATH || "").split(":")) {
    if (!dir) continue;
    const candidate = path.join(dir, name);
    try {
      fs.accessSync(candidate, fs.constants.X_OK);
      if (fs.statSync(candidate).isFile()) return candidate;
    } catch {}
  }
  return null;
};
if (shims) {
  let names = [];
  try {
    names = fs.readdirSync(shims);
  } catch {}
  const shadowed = names
    .map((name) => [name, resolve(name)])
    .filter(([name, found]) => found && found !== path.join(shims, name));
  if (shadowed.length) {
    const listed = shadowed.map(([name, found]) => `${name} → ${found}`).join(", ");
    console.log(`::warning::flatshift: these commands bypassed flatshift after a later step put another directory ahead of its shims in PATH: ${listed}. Run the flatshift action after every step that adds to PATH (toolchain setup, caches).`);
  }
}
const summary = process.env.GITHUB_STEP_SUMMARY;
const runnerHook = process.env.FLATSHIFT_RUNNER_BIN && process.env.ACTIONS_RUNNER_HOOK_JOB_COMPLETED;
const hostedWrite = process.env.STATE_write;
const envWrite = (process.env.FLATSHIFT_REMOTE_WRITE || "").trim();
const writes = hostedWrite === undefined ? envWrite === "true" : hostedWrite === "true";
const skipped = !binary
  ? "setup did not finish"
  : !process.env.FLATSHIFT_REMOTE_URL && hostedWrite === undefined
    ? "no remote"
    : `write ${hostedWrite || envWrite || "false"} (${process.env.STATE_write_reason || "unset"})`;
if (binary && writes) {
  const env = { ...process.env };
  const token = (process.env["INPUT_GITHUB-TOKEN"] || process.env.INPUT_GITHUB_TOKEN || "").trim();
  for (const name of Object.keys(env)) if (name.startsWith("INPUT_")) delete env[name];
  if (token) env.FLATSHIFT_GITHUB_TOKEN = token;
  const flushed = spawnSync(binary, ["remote", "flush"], { encoding: "utf8", env });
  process.stdout.write((flushed.stdout || "").trim() || flushed.status !== 0 ? flushed.stdout || "" : "flatshift remote flush: nothing queued\n");
  process.stdout.write(flushed.stderr || "");
  if (flushed.status !== 0) console.log("::warning::flatshift action: the queued uploads were not all flushed; they stay in the runner's spool");
  const budget = (flushed.stdout || "").split("\n").filter((line) => / over (budget|remote\.max_entry_bytes)/.test(line));
  if (budget.length && summary) fs.appendFileSync(summary, budget.map((line) => `- ${line.replace(/^flatshift remote flush: /, "")}\n`).join("") + "\n");
} else {
  console.log(`flatshift remote flush: upload skipped: ${skipped}`);
}
if (!binary || !summary) {
  console.log("flatshift action: no summary, setup did not finish");
} else if (runnerHook) {
  console.log("flatshift action: the runner's job-completed hook writes the summary");
} else {
  const strict = (process.env["INPUT_STRICT"] || "").trim() === "true";
  const args = ["verify-report", "--markdown", "--from-byte", process.env.STATE_events_from || "0"];
  if (strict) args.push("--strict");
  const report = spawnSync(binary, args, { encoding: "utf8" });
  if (process.env.STATE_hosted) {
    fs.appendFileSync(summary, `flatshift ${process.env.STATE_hosted.replace(/^hosted cache/, "hosted cache (GitHub OIDC)")}\n\n`);
  }
  fs.appendFileSync(summary, report.stdout || "");
  if (report.status !== 0) {
    console.log(`::error::flatshift verify found a false hit${strict ? " (strict: failing the job)" : ""}`);
    process.exitCode = strict ? 1 : 0;
  }
}
