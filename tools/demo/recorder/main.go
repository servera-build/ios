// Records what the iPhone app asks a development installation, for the app's demo: a reverse proxy in
// front of servera.localhost that keeps every GET answer under /api/v1, keyed by path and query.
package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"io"
	"log"
	"net/http"
	"net/http/httputil"
	"net/url"
	"os"
	"sort"
	"strings"
	"sync"
	"time"
)

type entry struct {
	Status      int    `json:"status"`
	ContentType string `json:"contentType"`
	Body        string `json:"body,omitempty"`   // text
	Base64      string `json:"base64,omitempty"` // binary
	Stream      bool   `json:"stream,omitempty"`
}

var (
	mu   sync.Mutex
	recs = map[string]entry{}
	out  = os.Args[1]
)

func key(r *http.Request) string {
	q := r.URL.Query()
	keys := make([]string, 0, len(q))
	for k := range q {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	var b strings.Builder
	for i, k := range keys {
		if i > 0 {
			b.WriteByte('&')
		}
		b.WriteString(k + "=" + q.Get(k))
	}
	return r.Method + " " + r.URL.Path + "?" + b.String()
}

func save() {
	raw, _ := json.MarshalIndent(map[string]any{"recordedAt": time.Now().UTC().Format(time.RFC3339), "answers": recs}, "", " ")
	_ = os.WriteFile(out+".tmp", raw, 0o600)
	_ = os.Rename(out+".tmp", out)
}

type tee struct {
	io.ReadCloser
	buf   bytes.Buffer
	done  func([]byte)
	start time.Time
	once  sync.Once
}

func (t *tee) Read(p []byte) (int, error) {
	n, err := t.ReadCloser.Read(p)
	if t.buf.Len() < 256<<10 {
		t.buf.Write(p[:n])
	}
	// A stream is kept as its first seconds.
	if err != nil || time.Since(t.start) > 6*time.Second {
		t.once.Do(func() { t.done(t.buf.Bytes()) })
	}
	return n, err
}

func (t *tee) Close() error {
	t.once.Do(func() { t.done(t.buf.Bytes()) })
	return t.ReadCloser.Close()
}

func main() {
	if prev, err := os.ReadFile(out); err == nil {
		var f struct{ Answers map[string]entry }
		if json.Unmarshal(prev, &f) == nil && f.Answers != nil {
			recs = f.Answers
		}
	}
	target, _ := url.Parse("http://servera.localhost")
	p := httputil.NewSingleHostReverseProxy(target)
	p.FlushInterval = -1
	orig := p.Director
	p.Director = func(r *http.Request) {
		orig(r)
		r.Host = "servera.localhost"
		r.Header.Del("Accept-Encoding")
	}
	p.ModifyResponse = func(resp *http.Response) error {
		r := resp.Request
		if r.Method != http.MethodGet || !strings.HasPrefix(r.URL.Path, "/api/v1/") {
			return nil
		}
		k := key(r)
		ct := resp.Header.Get("Content-Type")
		stream := strings.HasPrefix(ct, "text/event-stream")
		resp.Body = &tee{ReadCloser: resp.Body, start: time.Now(), done: func(b []byte) {
			e := entry{Status: resp.StatusCode, ContentType: ct, Stream: stream}
			if strings.Contains(ct, "json") || strings.HasPrefix(ct, "text/") || strings.Contains(ct, "svg") {
				e.Body = string(b)
			} else {
				e.Base64 = base64.StdEncoding.EncodeToString(b)
			}
			mu.Lock()
			recs[k] = e
			save()
			mu.Unlock()
			log.Printf("%d %s (%d bytes)", resp.StatusCode, k, len(b))
		}}
		return nil
	}
	log.Fatal(http.ListenAndServe("0.0.0.0:8098", p))
}
