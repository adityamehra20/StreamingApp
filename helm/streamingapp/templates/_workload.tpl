{{/* Deployment for one service. Call with (dict "root" $ "name" "auth") */}}
{{- define "streamingapp.deployment" -}}
{{- $root := .root -}}
{{- $name := .name -}}
{{- $svc := include "streamingapp.serviceValues" . | fromYaml -}}
{{- if $svc.enabled -}}
{{- $selector := dict "root" $root "component" $name -}}
{{- $annotations := dict -}}
{{- if $svc.backend -}}
{{- $_ := set $annotations "checksum/config" (include (print $root.Template.BasePath "/configmap.yaml") $root | sha256sum) -}}
{{- end -}}
{{- $annotations = merge $annotations ($svc.podAnnotations | default dict) -}}
{{- $waitMongo := and $svc.backend $root.Values.mongo.enabled -}}
{{- $waitRedis := and $svc.redis $root.Values.redis.enabled (not $root.Values.redis.externalUrl) -}}
{{- $redisUrl := include "streamingapp.redisUrl" $root -}}
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ $name }}
  namespace: {{ $root.Release.Namespace }}
  labels:
    {{- include "streamingapp.labels" $root | nindent 4 }}
    app.kubernetes.io/component: {{ $name }}
spec:
  {{- if not $svc.autoscaling.enabled }}
  replicas: {{ $svc.replicas | int }}
  {{- end }}
  revisionHistoryLimit: {{ $svc.revisionHistoryLimit | int }}
  minReadySeconds: {{ $svc.minReadySeconds | int }}
  # Rolling update (zero downtime)
  strategy:
    type: RollingUpdate
    rollingUpdate:
      maxUnavailable: {{ $svc.strategy.maxUnavailable }}
      maxSurge: {{ $svc.strategy.maxSurge }}
  selector:
    matchLabels:
      {{- include "streamingapp.selectorLabels" $selector | nindent 6 }}
  template:
    metadata:
      labels:
        {{- include "streamingapp.selectorLabels" $selector | nindent 8 }}
        {{- with $svc.podLabels }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
      {{- with $annotations }}
      annotations:
        {{- toYaml . | nindent 8 }}
      {{- end }}
    spec:
      serviceAccountName: {{ $root.Values.serviceAccount.name }}
      enableServiceLinks: false
      {{- with $root.Values.global.imagePullSecrets }}
      imagePullSecrets:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      terminationGracePeriodSeconds: {{ $svc.terminationGracePeriodSeconds | int }}
      {{- with $svc.podSecurityContext }}
      securityContext:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      # Spread replicas across nodes
      topologySpreadConstraints:
        - maxSkew: 1
          topologyKey: kubernetes.io/hostname
          whenUnsatisfiable: ScheduleAnyway
          labelSelector:
            matchLabels:
              {{- include "streamingapp.selectorLabels" $selector | nindent 14 }}
      {{- if or $waitMongo $waitRedis }}
      # Wait for MongoDB / Redis before starting
      initContainers:
        {{- if $waitMongo }}
        - name: wait-for-mongo
          image: {{ include "streamingapp.utilityImage" $root }}
          imagePullPolicy: {{ $root.Values.global.imagePullPolicy }}
          command:
            - sh
            - -c
            - |
              until nc -z -w 2 {{ include "streamingapp.mongoHost" $root }} {{ $root.Values.mongo.port | int }}; do
                echo "waiting for MongoDB"; sleep 2
              done
          {{- with $root.Values.utilityImage.resources }}
          resources:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          {{- with $svc.containerSecurityContext }}
          securityContext:
            {{- toYaml . | nindent 12 }}
          {{- end }}
        {{- end }}
        {{- if $waitRedis }}
        - name: wait-for-redis
          image: {{ include "streamingapp.utilityImage" $root }}
          imagePullPolicy: {{ $root.Values.global.imagePullPolicy }}
          command:
            - sh
            - -c
            - |
              until nc -z -w 2 {{ $root.Values.redis.name }} {{ $root.Values.redis.port | int }}; do
                echo "waiting for Redis"; sleep 2
              done
          {{- with $root.Values.utilityImage.resources }}
          resources:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          {{- with $svc.containerSecurityContext }}
          securityContext:
            {{- toYaml . | nindent 12 }}
          {{- end }}
        {{- end }}
      {{- end }}
      containers:
        - name: {{ $name }}
          image: {{ include "streamingapp.image" (dict "root" $root "image" $svc.image "tag" $svc.tag) }}
          imagePullPolicy: {{ $root.Values.global.imagePullPolicy }}
          ports:
            - name: http
              containerPort: {{ $svc.port | int }}
              protocol: TCP
          {{- if or $svc.backend $svc.env (and $svc.redis $redisUrl) }}
          env:
            {{- if $svc.backend }}
            - name: PORT
              valueFrom:
                configMapKeyRef:
                  name: {{ $root.Values.config.name }}
                  key: {{ printf "%s_PORT" (upper $name | replace "-" "_") }}
            {{- if $root.Values.mongo.enabled }}
            # Built from ConfigMap + Secret values (envFrom)
            - name: MONGO_URI
              {{- if $root.Values.mongo.auth.enabled }}
              value: "mongodb://$(MONGO_ROOT_USERNAME):$(MONGO_ROOT_PASSWORD)@$(MONGO_HOST):$(MONGO_PORT)/$(MONGO_DB)?authSource=admin"
              {{- else }}
              value: "mongodb://$(MONGO_HOST):$(MONGO_PORT)/$(MONGO_DB)"
              {{- end }}
            {{- end }}
            {{- end }}
            {{- if and $svc.redis $redisUrl }}
            - name: REDIS_URL
              value: {{ $redisUrl | quote }}
            {{- end }}
            {{- range $key, $value := $svc.env }}
            - name: {{ $key }}
              value: {{ $value | toString | quote }}
            {{- end }}
          {{- end }}
          {{- if $svc.backend }}
          envFrom:
            - configMapRef:
                name: {{ $root.Values.config.name }}
            - secretRef:
                name: {{ include "streamingapp.secretName" $root }}
          {{- end }}
          {{- if $svc.probes.startup.enabled }}
          startupProbe:
            {{- include "streamingapp.probe" (dict "path" $svc.healthPath "probe" $svc.probes.startup) | nindent 12 }}
          {{- end }}
          {{- if $svc.probes.readiness.enabled }}
          readinessProbe:
            {{- include "streamingapp.probe" (dict "path" $svc.healthPath "probe" $svc.probes.readiness) | nindent 12 }}
          {{- end }}
          {{- if $svc.probes.liveness.enabled }}
          livenessProbe:
            {{- include "streamingapp.probe" (dict "path" $svc.healthPath "probe" $svc.probes.liveness) | nindent 12 }}
          {{- end }}
          {{- if gt ($svc.preStopSleepSeconds | int) 0 }}
          lifecycle:
            # Keep serving while the ALB deregisters the pod
            preStop:
              exec:
                command: ["sh", "-c", "sleep {{ $svc.preStopSleepSeconds | int }}"]
          {{- end }}
          {{- with $svc.resources }}
          resources:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          {{- with $svc.containerSecurityContext }}
          securityContext:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          {{- with $svc.extraVolumeMounts }}
          volumeMounts:
            {{- toYaml . | nindent 12 }}
          {{- end }}
      {{- with $svc.extraVolumes }}
      volumes:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $svc.nodeSelector }}
      nodeSelector:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with $svc.tolerations }}
      tolerations:
        {{- toYaml . | nindent 8 }}
      {{- end }}
{{- end -}}
{{- end -}}

{{/* ClusterIP Service for one service. Call with (dict "root" $ "name" "auth") */}}
{{- define "streamingapp.service" -}}
{{- $root := .root -}}
{{- $name := .name -}}
{{- $svc := include "streamingapp.serviceValues" . | fromYaml -}}
{{- if $svc.enabled -}}
{{- $annotations := dict -}}
{{- if and $root.Values.ingress.enabled $root.Values.ingress.albHealthCheck -}}
{{- $_ := set $annotations "alb.ingress.kubernetes.io/healthcheck-path" $svc.healthPath -}}
{{- end -}}
{{- $annotations = merge ($svc.service.annotations | default dict) $annotations -}}
apiVersion: v1
kind: Service
metadata:
  name: {{ include "streamingapp.serviceName" . }}
  namespace: {{ $root.Release.Namespace }}
  labels:
    {{- include "streamingapp.labels" $root | nindent 4 }}
    app.kubernetes.io/component: {{ $name }}
  {{- with $annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  type: {{ $svc.service.type }}
  ports:
    - name: http
      port: {{ $svc.port | int }}
      targetPort: http
      protocol: TCP
  selector:
    {{- include "streamingapp.selectorLabels" (dict "root" $root "component" $name) | nindent 4 }}
{{- end -}}
{{- end -}}