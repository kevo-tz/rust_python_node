# rust_python_node

A public Docker image, `kevotz/rust_python_node`, with Rust, Node.js, Python (through uv) and build tools
for `linux/amd64` and `linux/arm64`. The product is the `Dockerfile`; the workflow
`.github/workflows/build-push-action.yml` tests and publishes it.

## Checks

Run from the repo root, and give the verifier these exact commands:

| Changed | Command |
|---|---|
| Any script | `shellcheck .github/scripts/*.sh scripts/*.sh && scripts/test-prune.sh` |
| Workflow | `docker run --rm -v "$PWD:/repo" -w /repo rhysd/actionlint:1.7.12` |
| `Dockerfile` or `.hadolint.yaml`: lint | `docker run --rm -v "$PWD:/mnt" -w /mnt hadolint/hadolint:v2.17.0 hadolint --config .hadolint.yaml --failure-threshold error Dockerfile` |
| `Dockerfile` or `scripts/dx-smoke.sh`: image | `docker build -t rpn:test . && scripts/dx-smoke.sh rpn:test` |

- `test-prune.sh` tests only the tag pruner. A change to `dx-smoke.sh` needs the image row too.
- The actionlint and hadolint versions here must match the workflow and the README: bump them together.
- The image build downloads the toolchains and is slow the first time. The image is about 2 GB.
- `dx-smoke.sh` covers the non-root quickstart only. CI also checks the image's defaults, OpenSSL builds
  and, after merge, arm64; those steps are in the workflow.
- Some hadolint warnings are left visible on purpose; `.hadolint.yaml` says which. Only errors block.

## Rules

- **Merging to `main` publishes** to Docker Hub. So do the Saturday rebuild and a manual run of the workflow,
  drills included: `repeat-promote` moves the release tags, and `fail-smoke` still pushes `rpn-staging`.
  Never start a run, or push images or tags, unless asked.
- **Version bumps:** the four `ARG`s at the top of the `Dockerfile` are the source. In the same change,
  update the README (version list and the pinned tag example) and `CHANGELOG.md`.
- **Compatibility:** other images build on this one. Keep what CI asserts: root user, `HOME=/home`,
  `UV_HOME=/home/.local/`, `DEBIAN_FRONTEND=noninteractive`, `WORKDIR /workspace`, `CMD ["bash"]`, no `//`
  in `PATH`, and the whole toolchain on `PATH` in login shells. The local checks do not cover all of these;
  the workflow's smoke test on the pull request does. Record anything users will notice in
  `CHANGELOG.md`.
- **Release gate:** a build is pushed only as `rpn-staging`; release tags move after the smoke tests pass,
  `latest` last. `sha-*` tags are never overwritten. Keep that order when editing the workflow.
- **apt:** packages are unpinned on purpose; the weekly build refreshes them through `APT_CACHE_BUST`. Keep
  that `ARG` in the final stage, after the Rust components.
- **Size:** CI warns above 600 MB compressed, and the image is at about 527 MB. `cmake` is left out on
  purpose.
- The `Dockerfile` uses LF line endings and ends with a newline; CI checks both.
- Deferred work and what would trigger it is in `TODOS.md`. Check it before proposing an improvement.

<!-- harness-kit:start -->
# Multi-model harness

Do the core work yourself, and use the other roles only as described.

## Roles
- **You (main session):** plan, write code, own the task.
- **Advisor:** if the advisor tool is available, consult it before committing to an approach on anything non-trivial, when the same error recurs, and before declaring the task done. Not for routine edits.
- **verifier subagent (Haiku):** delegate test runs, lints and builds to it. Never say tests pass unless the verifier reported `RESULT: PASS` with real output.
- **skeptic subagent (Opus):** adversarial review of the full pending change before every commit.

## Rules
1. **Work autonomously.** Permissions run in auto mode, so don't stop to ask before routine edits or commands. Stop and ask me before anything destructive or hard to reverse, or when the goal is ambiguous.
2. **Commit gate (git repos only).** Before `git commit`: run the verifier, then the skeptic, telling it the goal of the change and quoting the verifier output. When the skeptic ends with `VERDICT: approved`, a hook records approval for exactly that change; any later edit voids it. On `rejected`, fix the findings and re-run both. After 3 rejections of the same change, stop and ask me. Never write the approval marker or run `harness-kit.py approve` yourself; a hook blocks it.
3. **Report honestly.** Quote verifier output. Say `NOT RUN` when something was not run.
<!-- harness-kit:end -->
