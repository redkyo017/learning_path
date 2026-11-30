# opslab app

Small Go service (stdlib only) that learners break on purpose.

Endpoints: `/` `/healthz` `/readyz` `/echo` `/burn?ms=` `/slow?ms=` (ms max 120000) `/cache/{id}` `/nocache` `/status/{code}` (200-599) `/call/{name}` (only names in `TARGETS`).

Env: `PORT=8080 VERSION=dev KEEPALIVE_SECONDS=75 DRAIN_SECONDS=20 READY=true TARGETS=name=url,name=url`

On SIGTERM readiness turns 503, the app waits `DRAIN_SECONDS`, then finishes in-flight requests.

    go vet ./... && go test -race ./...
    docker build --platform linux/arm64 -t opslab-app:dev .
    docker run --rm -p 8080:8080 opslab-app:dev   # curl localhost:8080/echo

Shutdown rule: the ECS `stopTimeout` must be greater than `DRAIN_SECONDS` + the longest request you expect
(at defaults 30 - 20 = 10 s for requests to finish). The app waits for in-flight requests up to the 120 s
request cap, so `stopTimeout` is the real limit; after it, ECS sends SIGKILL.
