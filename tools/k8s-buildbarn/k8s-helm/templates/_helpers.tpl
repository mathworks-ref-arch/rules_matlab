{{/*
Copyright 2024-2026 The MathWorks, Inc.

Shared fragments, so the templates that matter stay readable. Nothing here needs editing
to deploy the farm — edit values.yaml.
*/}}

{{/*
The standard Helm labels, on every object's metadata and on every pod template.

NOT ON ANY selector.matchLabels. A Deployment's selector is immutable, so every selector in
this chart stays at the single stable `app:` label and these go alongside it. `app:` is also
what the Prometheus scrape config relabels into the `app` series label.
*/}}
{{- define "farm.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{/*
The image a worker pool's slots run, resolved from its `image:` key against
`.Values.images`. The same string reaches the runner container, the worker's advertised
platform, the scheduler's predeclared queue and the autoscaler's node group. A typo in the
key fails at render time, naming the keys that do exist.

  include "farm.workerImage" (dict "root" $ "family" $family "spec" $spec)
*/}}
{{- define "farm.workerImage" -}}
{{- $key := .spec.image | default .family -}}
{{- $image := index .root.Values.images $key | default "" -}}
{{- if not $image -}}
{{- fail (printf "workers.%s.image is %q, but .Values.images has no such key (it has: %s)" .family $key (keys .root.Values.images | sortAlpha | join ", ")) -}}
{{- end -}}
{{- $image -}}
{{- end -}}

{{/*
A worker pool's slot ids, space separated: "0 1 2" with no prefix, "cc0 cc1" with prefix
`cc`. Consumed by the volume-init container, which creates one build and one cache
directory per id.
*/}}
{{- define "farm.slotIds" -}}
{{- $spec := . -}}
{{- $ids := list -}}
{{- range $i := until (int $spec.slotsPerPod) -}}
{{- $ids = append $ids (printf "%s%d" ($spec.slotPrefix | toString) $i) -}}
{{- end -}}
{{- $ids | join " " -}}
{{- end -}}

{{/*
The node placement every worker pod shares. See `workerNodePool` in values.yaml; the label
and the taint have to be used together.
*/}}
{{- define "farm.workerNodePlacement" -}}
{{- with .Values.workerNodePool }}
{{- if .enabled }}
nodeSelector:
  {{ .key }}: {{ .value | quote }}
tolerations:
  - key: {{ .key }}
    operator: Equal
    value: {{ .value | quote }}
    effect: NoSchedule
{{- end }}
{{- end }}
{{- end -}}

{{/*
`maximumMessageSizeBytes`, as jsonnet arithmetic so the rendered config shows where the
number came from. THE SAME VALUE REACHES ALL FOUR COMPONENT CONFIGS — a limit that differs
between two hops fails at whichever hop is smaller.
*/}}
{{- define "farm.maximumMessageSizeBytes" -}}
{{ .Values.execution.maximumMessageSizeMiB }} * 1024 * 1024
{{- end -}}

{{/*
Sanity checks that are cheaper to fail at render time than to diagnose in a cluster.
Included once, from templates/storage.yaml, so one `helm template` exercises all of them.
*/}}
{{- define "farm.validate" -}}
{{- if not .Values.workers -}}
{{- fail "workers is empty: there would be no capacity and no platform queues. Define at least one pool." -}}
{{- end -}}
{{- range $family, $spec := .Values.workers -}}
{{- if lt (int $spec.slotsPerPod) 1 -}}
{{- fail (printf "workers.%s.slotsPerPod is %v; a pool with no slots advertises no capacity. Set replicas to 0 instead to idle a pool." $family $spec.slotsPerPod) -}}
{{- end -}}
{{- if not $spec.resources -}}
{{- fail (printf "workers.%s.resources.requests is unset. Requests are mandatory: a pod without them fits any node, so it never goes Pending, and Pending pods are the only input a cluster autoscaler has." $family) -}}
{{- end -}}
{{- if and $spec.licensed (not $.Values.licenseSecret) -}}
{{- fail (printf "workers.%s.licensed is true but licenseSecret is empty. The pool's workers would fail to start on the undefined MLM_LICENSE_TOKEN external variable." $family) -}}
{{- end -}}
{{- $_ := include "farm.workerImage" (dict "root" $ "family" $family "spec" $spec) -}}
{{- end -}}
{{- if and .Values.autoscaler.enabled (not .Values.autoscaler.prometheusEndpoint) -}}
{{- fail "autoscaler.enabled is true but autoscaler.prometheusEndpoint is empty. The CronJob would report success every minute and never scale anything." -}}
{{- end -}}
{{- end -}}
