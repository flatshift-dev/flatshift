# flatshift

Coming soon. https://flatshift.dev

## Preview: GitHub Actions

One step per job, before the steps it should speed up. Existing `cargo`, `npm`, `pnpm`, `pytest`… steps go through flatshift unchanged.

```yaml
- uses: actions/checkout@v5
- uses: flatshift-dev/flatshift@v0.1.10
  with:
    mode: verify   # default: run every check, report what would have been replayed and any false hit
- run: cargo test
```

On a runner where a current flatshift is already installed (`flatshift install --runner`), the step uses it as is; otherwise it installs the binaries of this release, checked against `SHA256SUMS`. Linux x86_64 and aarch64.
