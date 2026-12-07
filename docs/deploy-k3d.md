# Deploy to k3d with Traefik ingress

Steps only. k3d ships Traefik, so the chart's ingress works without extra setup.
Status: these steps were not run in this repo's test pass (k3d was not installed). The same chart was tested on kind, see the README.

## Before you start

- Docker, k3d, kubectl and Helm installed
- The image built locally: `make image` (tags `hello-api:local` and `ghcr.io/bhagyesh00/hello-api:<short SHA>`)

## Steps

1. Create the cluster. Map host port 8081 to the Traefik load balancer (avoids clashes with port 80).

   ```bash
   k3d cluster create demo -p "8081:80@loadbalancer"
   ```

2. Import the image into the cluster (k3d has no registry access to your local Docker images).

   ```bash
   SHA=$(git rev-parse --short HEAD)
   k3d image import ghcr.io/bhagyesh00/hello-api:$SHA -c demo
   ```

3. Install the chart with that tag.

   ```bash
   helm upgrade --install hello charts/hello-api --set image.tag=$SHA --wait --timeout 5m
   ```

4. Check the pods and the ingress.

   ```bash
   kubectl get pods,svc,ingress
   ```

5. Call the app through Traefik. `*.localtest.me` resolves to 127.0.0.1, so no hosts file edit is needed.

   ```bash
   curl http://hello.localtest.me:8081/hello
   ```

6. Optional: use a Secret for sensitive settings. Create it by hand and point the chart at it.

   ```bash
   kubectl create secret generic hello-secret --from-literal=API_TOKEN=example
   helm upgrade --install hello charts/hello-api --set image.tag=$SHA --set existingSecret=hello-secret --wait
   ```

7. Optional: monitoring. See the "Monitoring" section of the README.

## Clean up

```bash
k3d cluster delete demo
```

## Notes

- `make deploy` loads the image with `kind load`. On k3d use the `k3d image import` command above.
- Traefik on k3d serves plain HTTP by default. TLS needs a certificate and an `ingress.tls` block, which this chart does not include.
