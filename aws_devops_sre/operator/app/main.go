// Lab app for the operator track. Stdlib only.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"sync/atomic"
	"syscall"
	"time"
)

const maxMS = 120000

type config struct {
	Port      string
	Version   string
	Keepalive time.Duration // http.Server.IdleTimeout
	Drain     time.Duration // wait between readiness=503 and Shutdown
	Ready     bool
	Targets   map[string]string
}

func envOr(k, d string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return d
}

func envSeconds(k string, d int) time.Duration {
	n, err := strconv.Atoi(envOr(k, ""))
	if err != nil || n < 0 {
		n = d
	}
	return time.Duration(n) * time.Second
}

func parseTargets(s string) map[string]string {
	m := map[string]string{}
	for _, p := range strings.Split(s, ",") {
		k, v, ok := strings.Cut(strings.TrimSpace(p), "=")
		if ok && k != "" && v != "" {
			m[k] = v
		}
	}
	return m
}

func loadConfig() config {
	return config{
		Port:      envOr("PORT", "8080"),
		Version:   envOr("VERSION", "dev"),
		Keepalive: envSeconds("KEEPALIVE_SECONDS", 75),
		Drain:     envSeconds("DRAIN_SECONDS", 20),
		Ready:     envOr("READY", "true") != "false",
		Targets:   parseTargets(os.Getenv("TARGETS")),
	}
}

type app struct {
	cfg    config
	ready  atomic.Bool
	client *http.Client
}

func newApp(c config) *app {
	a := &app{cfg: c, client: &http.Client{
		Timeout:       5 * time.Second,
		Transport:     &http.Transport{Proxy: nil},
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}}
	a.ready.Store(c.Ready)
	return a
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	json.NewEncoder(w).Encode(v)
}

func msParam(w http.ResponseWriter, r *http.Request) (int, bool) {
	n, err := strconv.Atoi(r.URL.Query().Get("ms"))
	if err != nil || n < 0 || n > maxMS {
		writeJSON(w, 400, map[string]string{"error": "ms must be an integer 0..120000"})
		return 0, false
	}
	return n, true
}

func (a *app) handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /{$}", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, map[string]string{"service": "opslab", "version": a.cfg.Version})
	})
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, map[string]string{"status": "ok"})
	})
	mux.HandleFunc("GET /readyz", func(w http.ResponseWriter, r *http.Request) {
		if a.ready.Load() {
			writeJSON(w, 200, map[string]string{"status": "ready"})
			return
		}
		writeJSON(w, 503, map[string]string{"status": "not ready"})
	})
	mux.HandleFunc("GET /echo", func(w http.ResponseWriter, r *http.Request) {
		ip, _, err := net.SplitHostPort(r.RemoteAddr)
		if err != nil {
			ip = r.RemoteAddr
		}
		if x := r.Header.Get("X-Forwarded-For"); x != "" {
			ip, _, _ = strings.Cut(x, ",")
			ip = strings.TrimSpace(ip)
		}
		writeJSON(w, 200, map[string]any{"client_ip": ip, "remote_addr": r.RemoteAddr, "host": r.Host, "headers": r.Header})
	})
	mux.HandleFunc("GET /slow", func(w http.ResponseWriter, r *http.Request) {
		n, ok := msParam(w, r)
		if !ok {
			return
		}
		select {
		case <-time.After(time.Duration(n) * time.Millisecond):
		case <-r.Context().Done():
			return
		}
		writeJSON(w, 200, map[string]int{"slept_ms": n})
	})
	mux.HandleFunc("GET /burn", func(w http.ResponseWriter, r *http.Request) {
		n, ok := msParam(w, r)
		if !ok {
			return
		}
		end := time.Now().Add(time.Duration(n) * time.Millisecond)
		x := 1
		for time.Now().Before(end) && r.Context().Err() == nil {
			for i := 0; i < 100000; i++ {
				x = x*31 + i
			}
		}
		writeJSON(w, 200, map[string]int{"burned_ms": n})
	})
	mux.HandleFunc("GET /cache/{id}", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "public, max-age=60")
		writeJSON(w, 200, map[string]any{"id": r.PathValue("id"), "time": time.Now().UTC().Format(time.RFC3339Nano)})
	})
	mux.HandleFunc("GET /nocache", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		writeJSON(w, 200, map[string]any{"time": time.Now().UTC().Format(time.RFC3339Nano)})
	})
	mux.HandleFunc("GET /status/{code}", func(w http.ResponseWriter, r *http.Request) {
		c, err := strconv.Atoi(r.PathValue("code"))
		if err != nil || c < 200 || c > 599 {
			writeJSON(w, 400, map[string]string{"error": "code must be 200..599"})
			return
		}
		writeJSON(w, c, map[string]int{"status": c})
	})
	mux.HandleFunc("GET /call/{name}", func(w http.ResponseWriter, r *http.Request) {
		target, ok := a.cfg.Targets[r.PathValue("name")]
		if !ok {
			writeJSON(w, 404, map[string]string{"error": "unknown target"})
			return
		}
		start := time.Now()
		req, err := http.NewRequestWithContext(r.Context(), http.MethodGet, target, nil)
		if err != nil {
			writeJSON(w, 502, map[string]string{"error": err.Error()})
			return
		}
		resp, err := a.client.Do(req)
		if err != nil {
			writeJSON(w, 502, map[string]any{"target": r.PathValue("name"), "error": err.Error(), "elapsed_ms": time.Since(start).Milliseconds()})
			return
		}
		resp.Body.Close()
		writeJSON(w, 200, map[string]any{"target": r.PathValue("name"), "upstream_status": resp.StatusCode, "elapsed_ms": time.Since(start).Milliseconds()})
	})
	return mux
}

// run serves on ln until ctx is cancelled (SIGTERM), then fails readiness,
// waits Drain so the load balancer deregisters us, and finishes in-flight requests.
func (a *app) run(ctx context.Context, ln net.Listener) error {
	srv := &http.Server{Handler: a.handler(), IdleTimeout: a.cfg.Keepalive, ReadHeaderTimeout: 10 * time.Second}
	errc := make(chan error, 1)
	go func() { errc <- srv.Serve(ln) }()
	select {
	case err := <-errc:
		return err
	case <-ctx.Done():
	}
	a.ready.Store(false)
	log.Printf("shutdown: readiness off, draining %s", a.cfg.Drain)
	time.Sleep(a.cfg.Drain)
	// Wait up to the longest allowed request; the ECS stopTimeout is the real limit.
	sctx, cancel := context.WithTimeout(context.Background(), (maxMS+5000)*time.Millisecond)
	defer cancel()
	if err := srv.Shutdown(sctx); err != nil {
		log.Printf("shutdown: in-flight requests did not finish: %v; closing", err)
		srv.Close()
		return nil
	}
	if err := <-errc; !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}

func main() {
	cfg := loadConfig()
	ln, err := net.Listen("tcp", ":"+cfg.Port)
	if err != nil {
		log.Fatal(err)
	}
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, os.Interrupt)
	defer stop()
	log.Printf("opslab %s listening on %s", cfg.Version, ln.Addr())
	if err := newApp(cfg).run(ctx, ln); err != nil {
		log.Fatal(err)
	}
}
