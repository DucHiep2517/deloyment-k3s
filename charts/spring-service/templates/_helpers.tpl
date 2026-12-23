{{/*
Tên chung cho mọi tài nguyên của một service. Mặc định là tên chart: khi được gọi từ
umbrella chart apps/<hệ thống>/ với alias, Helm đặt tên chart = alias -> tên service = alias.
*/}}
{{- define "spring-service.fullname" -}}
{{- default .Chart.Name .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Label dùng để chọn pod (selector của Deployment và Service).
Selector của Deployment không sửa được sau khi tạo, nên chỉ giữ đúng một label "app".
*/}}
{{- define "spring-service.selectorLabels" -}}
app: {{ include "spring-service.fullname" . }}
{{- end }}

{{/*
Label gắn vào metadata của Deployment, Service, Ingress.
*/}}
{{- define "spring-service.labels" -}}
{{ include "spring-service.selectorLabels" . }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
app.kubernetes.io/version: {{ .Values.image.tag | default .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Host của Ingress: ingress.host nếu có, không thì <tên service>.localhost.
*/}}
{{- define "spring-service.host" -}}
{{- .Values.ingress.host | default (printf "%s.localhost" (include "spring-service.fullname" .)) }}
{{- end }}

{{/*
Image đầy đủ: [<global.imageRegistry>/]<image.repository>:<image.tag hoặc appVersion>.
global.imageRegistry do ApplicationSet truyền vào theo môi trường (local: registry k3d, AWS: ECR).
Không có global.imageRegistry thì giữ như cũ: <repository>:<tag>.
*/}}
{{- define "spring-service.image" -}}
{{- $repository := required "image.repository là bắt buộc trong mục của service trong apps/<hệ thống>/values.yaml" .Values.image.repository -}}
{{- $tag := .Values.image.tag | default .Chart.AppVersion -}}
{{- with (.Values.global).imageRegistry -}}
{{ . }}/{{ $repository }}:{{ $tag }}
{{- else -}}
{{ $repository }}:{{ $tag }}
{{- end -}}
{{- end }}
