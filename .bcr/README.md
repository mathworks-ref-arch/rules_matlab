# Bazel Central Registry publishing

Templates for opening a pull request against the [Bazel&trade; Central
Registry](https://github.com/bazelbuild/bazel-central-registry). Opening that pull request is
a manual step; the archive and its `integrity` hash are produced by CI.

| File | Purpose |
|------|---------|
| `metadata.template.json` | Module metadata (homepage, maintainers, repository). The registry fills in `versions`. |
| `source.template.json`   | Where to download the release archive and its `strip_prefix`. `{VERSION}` and the archive `integrity` are filled in at publish time. |
| `presubmit.yml`          | The build/test matrix the registry runs against a submitted version, driven by the `examples/` module. |

## How a release flows to BCR

1. Tag `vX.Y.Z`. The release archive stamps this version into `MODULE.bazel`.
2. The `release` job in `.github/workflows/ci.yml` builds `rules_matlab-vX.Y.Z.tar.gz`,
   computes its integrity hash, and attaches both to the GitHub&reg; release — the `url`
   `source.template.json` names.
3. **Manual step:** submit to the registry using these templates, pasting in the `integrity`
   value the release job reports (also in `dist/integrity.txt`, and attached to the release).

To produce the release archive locally:

```bash
tools/release/build_release_archive.sh X.Y.Z
```

<!-- Copyright 2026 The MathWorks, Inc. -->
