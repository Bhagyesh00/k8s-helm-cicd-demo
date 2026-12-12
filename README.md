# k8s-helm-cicd-demo

Demo / learning project. A small Spring Boot service with a Docker image, a Helm chart, a GitHub Actions pipeline and a local monitoring stack. It contains no company code.

Status: tested locally on kind. The GitHub Actions workflow has not run yet. See [What was tested](#what-was-tested).

## What it shows

- Spring Boot 4.2 on Java 21: one `/hello` endpoint, liveness and readiness probes from Actuator, Prometheus metrics at `/actuator/prometheus`
- Dockerfile: multi-stage build, JRE-only runtime image, Spring Boot layers so rebuilds reuse the cache, numeric non-root user (10001), heap sized from the container memory limit
- Helm chart: Deployment with readiness and liveness probes, resource requests and limits, settings in a ConfigMap (pods roll when it changes), an optional Secret you create by hand, Service, Traefik Ingress, optional HPA
- Pod security: runAsNonRoot, read-only root filesystem, no privilege escalation, all capabilities dropped, RuntimeDefault seccomp profile
- GitHub Actions: Maven build and tests, image build, Trivy scan (fails on fixable HIGH or CRITICAL), push to GHCR on `main` with the built-in `GITHUB_TOKEN` (no stored secrets), Helm lint, install on a kind cluster and a smoke test. The image tag is the commit SHA. Every action is pinned to a commit SHA
- Monitoring on a local cluster: kube-prometheus-stack (Prometheus and Grafana), a ServiceMonitor, an alert rule for restarting pods, a Grafana dashboard, and pod logs in Loki through Grafana Alloy

## Flow

push -> mvn verify -> docker build -> Trivy scan -> push to GHCR (main only) -> helm lint -> install on kind -> smoke test

On a pull request the image is built and scanned but not pushed. Helm lint, the kind install and the smoke test still run. The kind job builds its own copy of the image.

## Layout

```text
src/                                 Spring Boot app and tests
Dockerfile                           multi-stage build, non-root runtime
compose.yaml                         run the app with Docker only
charts/hello-api/
  Chart.yaml
  values.yaml
  templates/                         deployment, service, configmap, ingress, hpa, _helpers.tpl
.github/workflows/ci.yml             build-test, image and helm-kind jobs
monitoring/
  kube-prometheus-stack-values.yaml  small Prometheus and Grafana for a laptop
  loki-values.yaml                   single binary Loki, no persistence
  alloy-values.yaml                  ships hello-api pod logs to Loki
  servicemonitor.yaml                Prometheus scrapes /actuator/prometheus
  prometheusrule.yaml                alert: more than 2 restarts in 15 minutes
  dashboards/hello-api.json          requests, 5xx share, JVM heap, restarts
docs/deploy-k3d.md                   the same chart on k3d with Traefik
Makefile
```

## Run it locally

Needs: Docker. For Kubernetes also [kind](https://kind.sigs.k8s.io/), kubectl and Helm. `make test` needs Java 21 or newer (the Maven wrapper downloads Maven).

```bash
make test        # unit tests
make run         # docker compose, then open http://localhost:8080/hello
make stop
```

On kind:

```bash
make kind-up                                   # kind cluster "demo"
make deploy                                    # build the image, load it into kind, helm upgrade --install
kubectl get pods                               # 2 pods, both 1/1 Ready
kubectl port-forward svc/hello-hello-api 8080:80
curl http://localhost:8080/hello               # {"greeting":"Hello from Helm","version":"0.1.0"}
```

kind has no ingress controller, so use the port-forward. k3s and k3d ship Traefik, so the Ingress works there: see [docs/deploy-k3d.md](docs/deploy-k3d.md).

The greeting comes from `config.GREETING` in `values.yaml`. To change it:

```bash
helm upgrade hello charts/hello-api --reuse-values --set config.GREETING="Hi there" --wait
```

`--reuse-values` keeps the image tag that `make deploy` set. Without it the tag falls back to `0.1.0`, which does not exist, and the pods go to ImagePullBackOff. The pods roll by themselves, because the ConfigMap checksum is a pod annotation (`checksum/config`).

## Monitoring

Run this on the kind cluster from the step above.

```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo add grafana https://grafana.github.io/helm-charts
helm repo update

# Prometheus, Grafana, kube-state-metrics and the Prometheus operator
helm install monitoring prometheus-community/kube-prometheus-stack --version 94.5.0 \
  -n monitoring --create-namespace -f monitoring/kube-prometheus-stack-values.yaml --wait --timeout 10m

# Loki (single binary) and Alloy (sends the app's pod logs to Loki)
helm install loki grafana/loki --version 7.7.0 \
  -n monitoring -f monitoring/loki-values.yaml --wait --timeout 10m
helm install alloy grafana/alloy --version 1.16.1 \
  -n monitoring -f monitoring/alloy-values.yaml --wait

# Scrape config, alert rule and dashboard
kubectl apply -n monitoring -f monitoring/servicemonitor.yaml -f monitoring/prometheusrule.yaml
kubectl create configmap hello-api-dashboard -n monitoring --from-file=monitoring/dashboards/hello-api.json
kubectl label configmap hello-api-dashboard -n monitoring grafana_dashboard=1
```

Keep the release names (`monitoring`, `loki`) and the `monitoring` namespace. The Loki address in the values files and the service names below depend on them.

Grafana:

```bash
kubectl port-forward -n monitoring svc/monitoring-grafana 3000:80
```

Open http://localhost:3000 and sign in as `admin` / `admin` (local demo only). The dashboard is under Dashboards > hello-api. For logs, open Explore, pick Loki and run `{app="hello-api"}`.

Prometheus:

```bash
kubectl port-forward -n monitoring svc/monitoring-kube-prometheus-prometheus 9090:9090
```

Open http://localhost:9090. Status > Targets shows the two hello-api pods as up. Alerts shows `HelloApiPodRestarting`.

Notes:

- Alertmanager is off to save memory. The alert shows in the Prometheus UI only.
- Loki keeps logs in an emptyDir, so they are lost when the Loki pod is deleted.
- Alloy runs as one Deployment replica, not a DaemonSet. It reads logs through the Kubernetes API, so a DaemonSet would send every log once per node.
- Spring Boot writes most of its logs at startup. If Explore shows nothing, run `kubectl rollout restart deployment hello-hello-api` to get fresh lines.

## Problems found in testing

- Grafana went into CrashLoopBackOff, reason OOMKilled, with a 256Mi memory limit. It needs more at startup, so the limit is now 512Mi. This was confirmed by editing the running Deployment, not by reinstalling the chart.
- Loki crashed with `mkdir /var/loki: read-only file system`. With persistence off, the Loki chart mounts nothing at `/var/loki`, and the root filesystem is read-only. `loki-values.yaml` now mounts an emptyDir there. The StatefulSet kept the crashing pod on the old spec after the upgrade, so `loki-0` had to be deleted once to pick up the fix.
- The 5xx panel showed "No data" instead of 0 when there were no errors. The query now uses `or vector(0)`.

## Clean up

```bash
make kind-down       # deletes the cluster, the app and the monitoring stack
```

## What was tested

Local checks on a single-node kind cluster (kind v0.32.0, Kubernetes v1.36.1, Helm v4.1.4):

- `mvn verify`: 3 tests pass
- `helm lint charts/hello-api`: clean. `helm template` output accepted by `kubectl apply --dry-run=server`
- Chart installed on kind: 2 pods Ready, `/hello` answers 200 through the Service
- The greeting change with `--reuse-values`: pods rolled by themselves, image tag kept, `/hello` showed the new text
- kube-prometheus-stack 94.5.0 (installed with an earlier version of its values file), Loki chart 7.7.0 and Alloy chart 1.16.1 (installed with the values in `monitoring/`): both app pods scraped (target up), the alert rule loaded with health ok, the 4 dashboard queries return data, the dashboard loaded by the Grafana sidecar, the Loki data source connected, and app logs in Loki with `app`, `namespace`, `pod` and `container` labels
- Grafana's 512Mi memory limit was tested by changing the running Deployment to the new values. The switch that removes the Alertmanager data source was checked with `helm template` only

Not tested: a GitHub Actions run (the workflow has not run yet), the alert firing, a local Trivy scan, and the k3d steps in [docs/deploy-k3d.md](docs/deploy-k3d.md).

## What I learned

- `helm upgrade --set` without `--reuse-values` puts every other value back to the chart default. Here it reset the image tag, and the new pods went to ImagePullBackOff.
- A read-only root filesystem needs a writable volume wherever the app writes. Loki crashed until it got an emptyDir at `/var/loki`. A StatefulSet does not replace a crashing pod after a template change, so the pod has to be deleted once by hand.
- Memory limits need a real test: Grafana was OOMKilled at 256Mi and runs at 512Mi. Dashboards need the same care: a rate over zero errors is "No data", and `or vector(0)` turns it into 0.
