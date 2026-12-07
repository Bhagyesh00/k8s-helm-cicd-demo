IMAGE     ?= ghcr.io/bhagyesh00/hello-api
LOCAL_IMG ?= hello-api:local
CLUSTER   ?= demo
SHA       := $(shell git rev-parse --short HEAD)
RELEASE   ?= hello
NAMESPACE ?= default

.PHONY: build test image run stop kind-up kind-down deploy

build:            ## Build the jar (runs the tests too)
	./mvnw -B package

test:             ## Run the unit tests
	./mvnw -B verify

image:            ## Build the Docker image (local tag and SHA tag)
	docker build -t $(LOCAL_IMG) -t $(IMAGE):$(SHA) .

run:              ## Start the app with docker compose on http://localhost:8080/hello
	docker compose up --build -d
	@echo "Open http://localhost:8080/hello"

stop:             ## Stop docker compose
	docker compose down

kind-up:          ## Create a local kind cluster
	kind create cluster --name $(CLUSTER)

kind-down:        ## Delete the local kind cluster
	kind delete cluster --name $(CLUSTER)

deploy: image     ## Load the SHA-tagged image into kind and helm upgrade --install
	kind load docker-image $(IMAGE):$(SHA) --name $(CLUSTER)
	helm upgrade --install $(RELEASE) charts/hello-api \
	  -n $(NAMESPACE) --create-namespace \
	  --set image.tag=$(SHA) \
	  --wait --timeout 5m
