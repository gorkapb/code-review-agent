{{/*
Expand the name of the chart.
*/}}
{{- define "code-review-agent.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "code-review-agent.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "code-review-agent.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "code-review-agent.labels" -}}
helm.sh/chart: {{ include "code-review-agent.chart" . }}
{{ include "code-review-agent.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "code-review-agent.selectorLabels" -}}
app.kubernetes.io/name: {{ include "code-review-agent.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Labels for one component (api, worker, migrate).
*/}}
{{- define "code-review-agent.componentLabels" -}}
{{ include "code-review-agent.labels" .root }}
app.kubernetes.io/component: {{ .component }}
{{- end }}

{{- define "code-review-agent.componentSelectorLabels" -}}
{{ include "code-review-agent.selectorLabels" .root }}
app.kubernetes.io/component: {{ .component }}
{{- end }}

{{- define "code-review-agent.image" -}}
{{ printf "%s:%s" .Values.image.repository (.Values.image.tag | default .Chart.AppVersion) }}
{{- end }}

{{/*
Service names of the bundled dependencies, computed with their own fullname
helpers so nameOverride / fullnameOverride in their values are respected.
*/}}
{{- define "code-review-agent.postgresHost" -}}
{{ include "postgres.fullname" (dict "Values" .Values.postgres "Chart" (dict "Name" "postgres") "Release" .Release) }}
{{- end }}

{{- define "code-review-agent.redisHost" -}}
{{ include "redis.fullname" (dict "Values" .Values.redis "Chart" (dict "Name" "redis") "Release" .Release) }}
{{- end }}

{{/*
Environment for every app container. The existing Secret comes in through
envFrom; DATABASE_URL then refers to its POSTGRES_* keys with $(VAR), which
Kubernetes expands at container start, so no secret value enters the manifest.
*/}}
{{- define "code-review-agent.envFrom" -}}
- secretRef:
    name: {{ required "existingSecret is required" .Values.existingSecret }}
{{- end }}

{{- define "code-review-agent.env" -}}
{{- range $key, $value := .Values.env }}
- name: {{ $key }}
  value: {{ $value | quote }}
{{- end }}
{{- if .Values.postgres.enabled }}
- name: DATABASE_URL
  value: "postgresql://$(POSTGRES_USER):$(POSTGRES_PASSWORD)@{{ include "code-review-agent.postgresHost" . }}:5432/$(POSTGRES_DB)"
{{- end }}
{{- if .Values.redis.enabled }}
- name: REDIS_URL
  value: "redis://{{ include "code-review-agent.redisHost" . }}:6379"
{{- end }}
{{- end }}

{{/*
Init container that holds the api and worker until the schema is at head,
so they never start against a database the migration hook has not reached.
*/}}
{{- define "code-review-agent.waitForMigrations" -}}
- name: wait-for-migrations
  image: {{ include "code-review-agent.image" . }}
  imagePullPolicy: {{ .Values.image.pullPolicy }}
  command: ["sh", "-c", "until uv run alembic current 2>/dev/null | grep -q '(head)'; do echo waiting for migrations; sleep 3; done"]
  envFrom:
    {{- include "code-review-agent.envFrom" . | nindent 4 }}
  env:
    {{- include "code-review-agent.env" . | nindent 4 }}
{{- end }}
