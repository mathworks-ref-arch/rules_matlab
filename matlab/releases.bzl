# Copyright 2026 The MathWorks, Inc.

"""MATLAB release helpers.

Releases are OPEN-ENDED: `rules_matlab` ships no allow-list. A consumer configures
whatever release(s) they have via `matlab.toolchain(release = ...)`, and the `matlab` module
extension mints the matching `matlab_version` `constraint_value` in the generated
`@matlab_toolchains` repo. "Valid" is therefore exactly the set the consumer configured,
and a release is validated against that set so a typo still fails loudly.

Release strings are normalized to the lowercase, no-space form label names require (Bazel
target names cannot contain spaces): "R2026a" -> "r2026a".
"""

def normalize_release(release):
    """Normalize a release string to its label form: "R2026a" -> "r2026a"."""
    return release.replace(" ", "").lower()

def validate_content_addressed(image, source):
    """Fail unless `image` is content-addressed.

    Reproducibility by digest is a hard requirement and a floating tag (…:r2026a) defeats
    it. Accepted: a registry digest (…@sha256:…, stable across engines and mirrors) or a
    local content-addressed image ID (sha256:…, what an un-pushed dev build has). `source`
    names the caller for the error message.

    Shared by every place that takes an image — the module extension's local-docker path,
    the matlab_toolchain rule, and the matlab_exec_platform helper — so the rule cannot
    drift across them.
    """
    if "@sha256:" not in image and not image.startswith("sha256:"):
        fail(source + " must be content-addressed: a registry digest " +
             "(…@sha256:…) or a local image ID (sha256:…). Got: " + image)
