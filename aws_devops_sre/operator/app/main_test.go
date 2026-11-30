package main

import (
	"context"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func testApp(targets map[string]string) *app {
	a := newApp(config{Port: "0", Version: "test", Targets: targets, Drain: 50 * time.Millisecond, Keepalive: 75 * time.Second})
	a.ready.Store(true)
	return a
}

func do(a *app, method, path string, hdr map[string]string) *httptest.ResponseRecorder {
	r := httptest.NewRequest(method, path, nil)
	for k, v := range hdr {
		r.Header.Set(k, v)
	}
	w := httptest.NewRecorder()
	a.handler().ServeHTTP(w, r)
	return w
}

func TestCallRejectsUnknownName(t *testing.T) {
	var hits int32
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { atomic.AddInt32(&hits, 1) }))
	defer up.Close()
	a := testApp(map[string]string{"partner": up.URL})
	if w := do(a, "GET", "/call/evil", nil); w.Code != 404 {
		t.Fatalf("code %d", w.Code)
	}
	if w := do(a, "GET", "/call/http:%2F%2F"+strings.TrimPrefix(up.URL, "http://"), nil); w.Code != 404 {
		t.Fatalf("url-as-name code %d", w.Code)
	}
	if atomic.LoadInt32(&hits) != 0 {
		t.Fatal("outbound request made")
	}
}

func TestCallReachesNamedTarget(t *testing.T) {
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(418) }))
	defer up.Close()
	a := testApp(map[string]string{"partner": up.URL})
	w := do(a, "GET", "/call/partner", nil)
	if w.Code != 200 {
		t.Fatalf("code %d", w.Code)
	}
	var m map[string]any
	json.Unmarshal(w.Body.Bytes(), &m)
	if m["upstream_status"] != float64(418) {
		t.Fatalf("body %s", w.Body)
	}
}

func TestReadyFalseIs503WhileHealthIs200(t *testing.T) {
	a := testApp(nil)
	a.ready.Store(false)
	if w := do(a, "GET", "/readyz", nil); w.Code != 503 {
		t.Fatalf("readyz %d", w.Code)
	}
	if w := do(a, "GET", "/healthz", nil); w.Code != 200 {
		t.Fatalf("healthz %d", w.Code)
	}
}

func TestCacheHeaders(t *testing.T) {
	a := testApp(nil)
	if h := do(a, "GET", "/cache/1", nil).Header().Get("Cache-Control"); h != "public, max-age=60" {
		t.Fatalf("cache %q", h)
	}
	if h := do(a, "GET", "/nocache", nil).Header().Get("Cache-Control"); h != "no-store" {
		t.Fatalf("nocache %q", h)
	}
}

func TestSlowCapped(t *testing.T) {
	a := testApp(nil)
	if w := do(a, "GET", "/slow?ms=120001", nil); w.Code != 400 {
		t.Fatalf("code %d", w.Code)
	}
	if w := do(a, "GET", "/slow?ms=abc", nil); w.Code != 400 {
		t.Fatalf("code %d", w.Code)
	}
	if w := do(a, "GET", "/burn?ms=120001", nil); w.Code != 400 {
		t.Fatalf("burn code %d", w.Code)
	}
	if w := do(a, "GET", "/slow?ms=5", nil); w.Code != 200 {
		t.Fatalf("code %d", w.Code)
	}
}

func TestEchoShowsXFF(t *testing.T) {
	a := testApp(nil)
	w := do(a, "GET", "/echo", map[string]string{"X-Forwarded-For": "203.0.113.9, 10.0.0.1"})
	var m struct {
		ClientIP string              `json:"client_ip"`
		Headers  map[string][]string `json:"headers"`
		Host     string              `json:"host"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &m); err != nil {
		t.Fatal(err)
	}
	if m.Headers["X-Forwarded-For"][0] != "203.0.113.9, 10.0.0.1" || m.ClientIP == "" || m.Host == "" {
		t.Fatalf("body %s", w.Body)
	}
}

func TestBadStatusIs400(t *testing.T) {
	a := testApp(nil)
	for _, p := range []string{"/status/99", "/status/600", "/status/x"} {
		if w := do(a, "GET", p, nil); w.Code != 400 {
			t.Fatalf("%s %d", p, w.Code)
		}
	}
	if w := do(a, "GET", "/status/503", nil); w.Code != 503 {
		t.Fatalf("code %d", w.Code)
	}
}

func TestCallDoesNotFollowRedirects(t *testing.T) {
	var hits int32
	other := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { atomic.AddInt32(&hits, 1) }))
	defer other.Close()
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, other.URL, http.StatusFound)
	}))
	defer up.Close()
	a := testApp(map[string]string{"partner": up.URL})
	w := do(a, "GET", "/call/partner", nil)
	var m map[string]any
	json.Unmarshal(w.Body.Bytes(), &m)
	if w.Code != 200 || m["upstream_status"] != float64(302) {
		t.Fatalf("body %s", w.Body)
	}
	if atomic.LoadInt32(&hits) != 0 {
		t.Fatal("redirect was followed")
	}
}

func TestShutdownCompletesInflight(t *testing.T) {
	const drain = 300 * time.Millisecond
	a := testApp(nil)
	a.cfg.Drain = drain
	ln, _ := net.Listen("tcp", "127.0.0.1:0")
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan error, 1)
	go func() { done <- a.run(ctx, ln) }()
	base := "http://" + ln.Addr().String()
	type res struct {
		code int
		err  error
	}
	rc := make(chan res, 1)
	go func() {
		resp, err := http.Get(base + "/slow?ms=800")
		if err != nil {
			rc <- res{0, err}
			return
		}
		io.Copy(io.Discard, resp.Body)
		resp.Body.Close()
		rc <- res{resp.StatusCode, nil}
	}()
	time.Sleep(100 * time.Millisecond)
	cancel() // SIGTERM equivalent
	cancelAt := time.Now()
	fresh := &http.Client{Transport: &http.Transport{DisableKeepAlives: true}, Timeout: 2 * time.Second}
	for {
		resp, err := fresh.Get(base + "/readyz")
		if err != nil {
			t.Fatalf("server stopped accepting during drain: %v", err)
		}
		resp.Body.Close()
		if resp.StatusCode == 503 {
			break
		}
		if time.Since(cancelAt) > time.Second {
			t.Fatal("readyz never turned 503")
		}
		time.Sleep(10 * time.Millisecond)
	}
	select {
	case r := <-rc:
		t.Fatalf("in-flight request returned early: %+v", r)
	default:
	}
	r := <-rc
	if r.err != nil || r.code != 200 {
		t.Fatalf("inflight: %+v", r)
	}
	if err := <-done; err != nil {
		t.Fatal(err)
	}
	if el := time.Since(cancelAt); el < drain {
		t.Fatalf("run returned after %s, before drain %s", el, drain)
	}
}
