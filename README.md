# flatshift

Coming soon. https://flatshift.dev

## Preview: GitHub Actions

One step per job, before the steps it should speed up. Existing `cargo`, `npm`, `pnpm`, `pytest`… steps go through flatshift unchanged.

```yaml
- uses: actions/checkout@v5
- uses: flatshift-dev/flatshift@v0.1.20
  with:
    mode: verify   # default: run every check, report what would have been replayed and any false hit
- run: cargo test
```

On a self-hosted runner set up by `sudo flatshift install --runner`, the step uses the runner's flatshift as is when it is current and out of the jobs' reach (owned by root, like its shims and job hooks); otherwise it installs the binaries of this release for that job only, checked against `SHA256SUMS`, and never rewrites what the runner's later jobs run. Linux x86_64 and aarch64.
