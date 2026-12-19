package main

import (
	"archive/zip"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

func TestEnvelope(t *testing.T) {
	pub, key, _ := ed25519.GenerateKey(nil)
	item := updateInfo{Version: "1.1.2", Build: 1, Schema: 1, Base: "1.1.1-1", Tree: fmt.Sprintf("%064d", 1)}
	item.Portable = artifact{"Railway-Atlas-1.1.2-Web-PWA.zip", 234, fmt.Sprintf("%064d", 2)}
	item.Patch = artifact{"Railway-Atlas-1.1.2-Web-Update.zip", 221, fmt.Sprintf("%064d", 3)}
	payload, _ := json.Marshal(item)
	env := envelope{payload, ed25519.Sign(key, payload)}
	data, _ := json.Marshal(env)
	if m, e := signedManifest(data, pub); e != nil || m.id() != "1.1.2-1" {
		t.Fatal(e)
	}
	env.Signature[0] ^= 1
	data, _ = json.Marshal(env)
	if _, e := signedManifest(data, pub); e == nil {
		t.Fatal("damaged signature")
	}
	if versionNumber("1.1.2-1") <= versionNumber("1.1.1-36") || versionNumber("../../1.1.2-1") >= 0 {
		t.Fatal("version order")
	}
}
func TestPackage(t *testing.T) {
	for _, bad := range []string{"../test", "/ab", "a//b", "a/./b", "a/../../b", "a\\b", "foo:1", ".test", "secret/.x"} {
		if safeWebPath(bad) {
			t.Fatal(bad)
		}
	}
	base := t.TempDir()
	old := filepath.Join(base, "Web")
	os.Mkdir(old, 0700)
	os.WriteFile(filepath.Join(old, "old.js"), []byte("original"), 0600)
	os.WriteFile(filepath.Join(old, "private.data"), []byte("never"), 0600)
	ledger, _ := json.Marshal(map[string]string{"index.html": fmt.Sprintf("%x", sha256.Sum256([]byte("new"))), "old.js": fmt.Sprintf("%x", sha256.Sum256([]byte("original")))})
	info := updateInfo{Tree: fmt.Sprintf("%x", sha256.Sum256(ledger))}
	archive := filepath.Join(base, "patch.zip")
	f, _ := os.Create(archive)
	z := zip.NewWriter(f)
	w, _ := z.Create("update-files.json")
	w.Write(ledger)
	w, _ = z.Create("Web/index.html")
	w.Write([]byte("new"))
	z.Close()
	f.Close()
	out := filepath.Join(base, "next")
	if e := expand(archive, old, out, info, true); e != nil {
		t.Fatal(e)
	}
	if _, e := os.Stat(filepath.Join(out, "private.data")); e == nil {
		t.Fatal("copied unrelated data")
	}
	if string(mustRead(t, filepath.Join(out, "index.html"))) != "new" {
		t.Fatal("new resource missing")
	}
	os.WriteFile(filepath.Join(old, "old.js"), []byte("bad"), 0600)
	if expand(archive, old, filepath.Join(base, "broken"), info, true) == nil {
		t.Fatal("accepted damaged base")
	}
	u := newUpdates(old)
	r := httptest.NewRequest("POST", "http://127.0.0.1:18763/desktop/apply", nil)
	r.Header.Set("Origin", "https://example.com")
	res := httptest.NewRecorder()
	u.handle(res, r)
	if res.Code != 403 || u.site.Load().root != old {
		t.Fatal("cross-origin write")
	}
}
func mustRead(t *testing.T, p string) []byte {
	b, e := os.ReadFile(p)
	if e != nil {
		t.Fatal(e)
	}
	return b
}
