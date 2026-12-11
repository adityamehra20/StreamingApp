{{/* Chart name, optionally overridden */}}
{{- define "streamingapp.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "streamingapp.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/* Labels applied to every object */}}
{{- define "streamingapp.labels" -}}
helm.sh/chart: {{ include "streamingapp.chart" . }}
app.kubernetes.io/name: {{ include "streamingapp.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: {{ include "streamingapp.name" . }}
{{- with .Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* Selector labels. Call with (dict "root" $ "component" "auth") */}}
{{- define "streamingapp.selectorLabels" -}}
app.kubernetes.io/name: {{ include "streamingapp.name" .root }}
app.kubernetes.io/instance: {{ .root.Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{/*
Values of one service merged over .Values.defaults, returned as YAML.
Call with (dict "root" $ "name" "auth") and pipe through fromYaml.
Security contexts replace the default instead of merging, so a service can drop default fields.
*/}}
{{- define "streamingapp.serviceValues" -}}
{{- $raw := index .root.Values.services .name -}}
{{- if not $raw -}}
{{- fail (printf "services.%s is not defined in the values" .name) -}}
{{- end -}}
{{- $merged := mergeOverwrite (deepCopy .root.Values.defaults) (deepCopy $raw) -}}
{{- range $key := list "podSecurityContext" "containerSecurityContext" -}}
{{- if hasKey $raw $key -}}
{{- $_ := set $merged $key (index $raw $key) -}}
{{- end -}}
{{- end -}}
{{- toYaml $merged -}}
{{- end -}}

{{/* Application image reference. Call with (dict "root" $ "image" "streaming-auth" "tag" "1.0.0") */}}
{{- define "streamingapp.image" -}}
{{- $registry := .root.Values.global.imageRegistry | default "" | toString | trimSuffix "/" -}}
{{- if contains "REPLACE_" $registry -}}
{{- fail "global.imageRegistry still contains a placeholder. Pass --set global.imageRegistry=<your registry>" -}}
{{- end -}}
{{- if $registry -}}
{{- printf "%s/%s:%s" $registry .image (toString .tag) -}}
{{- else -}}
{{- printf "%s:%s" .image (toString .tag) -}}
{{- end -}}
{{- end -}}

{{/* Kubernetes Service name of an application service. Call with (dict "root" $ "name" "auth") */}}
{{- define "streamingapp.serviceName" -}}
{{- printf "%s%s" .name .root.Values.serviceNameSuffix -}}
{{- end -}}

{{- define "streamingapp.secretName" -}}
{{- .Values.secret.existingSecret | default .Values.secret.name -}}
{{- end -}}

{{/* In-cluster DNS name of MongoDB: mongo.<namespace>.svc */}}
{{- define "streamingapp.mongoHost" -}}
{{- printf "%s.%s.svc" .Values.mongo.name .Release.Namespace -}}
{{- end -}}

{{- define "streamingapp.redisUrl" -}}
{{- if .Values.redis.externalUrl -}}
{{- .Values.redis.externalUrl -}}
{{- else if .Values.redis.enabled -}}
{{- printf "redis://%s:%d" .Values.redis.name (.Values.redis.port | int) -}}
{{- end -}}
{{- end -}}

{{/* Comma separated list of browser origins allowed by the backends (CORS) */}}
{{- define "streamingapp.clientUrls" -}}
{{- $urls := list -}}
{{- if .Values.config.publicUrl -}}
{{- $urls = append $urls (trimSuffix "/" .Values.config.publicUrl) -}}
{{- end -}}
{{- if and .Values.ingress.enabled .Values.ingress.host -}}
{{- $scheme := ternary "https" "http" .Values.ingress.tls.enabled -}}
{{- $urls = append $urls (printf "%s://%s" $scheme .Values.ingress.host) -}}
{{- end -}}
{{- range $url := splitList "," (.Values.config.clientUrls | default "") -}}
{{- if trim $url -}}
{{- $urls = append $urls (trim $url) -}}
{{- end -}}
{{- end -}}
{{- join "," ($urls | uniq) -}}
{{- end -}}

{{/* HTTP probe body. Call with (dict "path" "/health" "probe" $svc.probes.readiness) */}}
{{- define "streamingapp.probe" -}}
httpGet:
  path: {{ .path }}
  port: http
periodSeconds: {{ .probe.periodSeconds | int }}
timeoutSeconds: {{ .probe.timeoutSeconds | int }}
failureThreshold: {{ .probe.failureThreshold | int }}
{{- end -}}

{{- define "streamingapp.utilityImage" -}}
{{- printf "%s:%s" .Values.utilityImage.image (toString .Values.utilityImage.tag) -}}
{{- end -}}