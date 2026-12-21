# Passing MATLAB credentials safely

> Nothing this ruleset ships puts your license token into the build graph, an action key, a
> cache entry, or an image layer — see [**What ships is
> safe**](#what-ships-is-safe).
>
> One flag you add yourself undoes that: forwarding the token with `--test_env` / `--run_env` /
> `--action_env` while `--disk_cache`, `--remote_cache`, or `--remote_executor` is in play — see
> [**Never forward the token once a cache is
> involved**](#never-forward-the-token-once-a-cache-is-involved).

Anything Bazel&trade; resolves into an action becomes part of that action's key, and an action key is
written to every cache the build touches.

For what a batch token is and which license types work in a container, see
[licensing.md](licensing.md). For the exact `--repo_env` / `--env-file` / `*_env` wiring of
each mechanism, see [toolchains.md → Licensing](toolchains.md#licensing).

## What ships is safe

In every execution mode and every configuration this repository ships, the token's value stays
out of the build graph, every action key, every cache entry, and every image layer. Nothing to
configure.

- **The rules' own actions declare an explicit environment with no slot for a token.**
  `simulink_codegen`, `simulink_build` and `matlab_build` run hermetic build actions that do not
  read `--action_env`, so a token cannot reach them that way — or leak that way.
- **The local-docker launcher passes the token into the container by name**
  (`docker run -e MLM_LICENSE_TOKEN`), never on the argv. What the build graph sees is the
  *path* to an `--env-file`, or a `port@host` locator.
- **No shipped config forwards a token on a cached or remote config.** On remote execution
  the credential comes from the executor's own secret store.

| Mode | How the credential arrives | What enters the graph |
|---|---|---|
| **Host execution** | an installed license — nothing to pass | nothing |
| **Local-docker** | an `--env-file` named by `MATLAB_LOCAL_DOCKER_ENV_FILE`, or a manager reached via `MATLAB_LOCAL_DOCKER_LICENSE_FILE=port@host` | the **path** or `port@host`, never the token value |
| **Remote execution** | the executor's secret store, injected worker-side | nothing — forward nothing from the client |

On remote execution the worker assembles each action's environment **after** the action's
`Command` has been hashed, so a worker-injected token is never hashed or stored.

### Confirm it on your own checkout

Whether the guarantee holds on your machine depends on your rc files:

```bash
# Expect no output. Any hit is a forward: check it against the next section.
grep -rn -E '\-\-(test|run|action)_env=MLM_LICENSE_TOKEN' \
  .bazelrc user.bazelrc */.bazelrc */user.bazelrc 2>/dev/null
```

Run it from wherever you invoke Bazel, and follow any `import` / `try-import` lines. A
clean result covers your *configuration* only — not a flag typed on the command line.

## Never forward the token once a cache is involved

> **Do not put `MLM_LICENSE_TOKEN` on `--test_env`, `--run_env`, or `--action_env` while
> `--disk_cache`, `--remote_cache`, or `--remote_executor` is in play.** That applies in an
> rc file and on the command line, with `=value` and without it. It writes your token into
> the cache in plaintext.

Name-only forwarding — `--test_env=MLM_LICENSE_TOKEN`, with no `=value` — is **not** a
reference. Bazel resolves the value client-side, and a content-addressed cache writes that
value in plaintext into the REv2 `Command` protos for the spawn. Changing the value changes the
action digest, so the token is part of the cache *key* as well as its contents.

This follows the remote-execution API, not the executor, so **`--disk_cache`,
`--remote_cache`, and `--remote_executor` all trigger it.**

| | Plain local build | Any of `--disk_cache` / `--remote_cache` / `--remote_executor` |
|---|---|---|
| Value resolved into the action's environment | yes | yes |
| Changing the value re-runs the test | yes | yes |
| Token recoverable in **plaintext** from the cache | **no** — only a fingerprint is stored | **yes** — verbatim in the `Command` blob |
| Who can read it | nobody | anyone who can read the cache |

A remote executor adds a second, non-security failure: a client-supplied token
**overrides** the one the worker was provisioned with, so a stale value in one developer's
shell reddens tests against a correctly licensed farm.

### What to do instead

| If you are on | Do this |
|---|---|
| **remote execution** | Forward nothing. License the workers from the executor's secret store — [`tools/k8s-buildbarn/`](../tools/k8s-buildbarn/README.md) shows that wiring on a Buildbarn farm. |
| **local-docker**, with any cache flag | Point `MATLAB_LOCAL_DOCKER_ENV_FILE` at a gitignored env file outside the workspace. Only the path enters the graph, and that file is what reaches `simulink_codegen` anyway. |
| **host execution** | Use an installed license, or a network license manager via `MLM_LICENSE_FILE=port@host`. |
| a **plain local build**, no cache flag | A name-only forward is fine. Scope it to a local-only config. |

### Two habits that prevent this by accident

- **Never write a bare `test --test_env=MLM_LICENSE_TOKEN` line.** An unscoped rc line
  applies to *every* config, including a remote one, and nothing warns you. Scope it:
  `test:linux_docker_sandbox --test_env=…`.
- **Keep the token out of your interactive shell.** Put it in the env file the launcher
  reads rather than `export`ing it. Then a `--test_env=MLM_LICENSE_TOKEN` typed in
  frustration forwards an unset variable — a no-op instead of a leak. This is the only
  thing that covers the command line.

## One diagnostic can print your environment

MATLAB&reg; writes a startup crash dump into a temp directory the launcher deletes on the way out,
so the action normally fails with only an exit status. `MATLAB_LAUNCHER_DEBUG=1` echoes that
dump to stderr first (Linux&reg; and macOS&reg;):

```bash
bazel run  //:hello --run_env=MATLAB_LAUNCHER_DEBUG=1
bazel test //...    --test_env=MATLAB_LAUNCHER_DEBUG=1
```

**A MATLAB crash dump can include the process environment**, so on a batch-token lane that
output can carry your token into a CI log. It is off by default, only the exact string `1`
turns it on, and it belongs on a run you read yourself — never in a shared rc file.

`simulink_codegen`, `simulink_build` and `matlab_build` do not read `--action_env`, so this
cannot be turned on for them at all: a crash inside a hermetic build action still reports only
its exit status.

<!-- Copyright 2026 The MathWorks, Inc. -->
