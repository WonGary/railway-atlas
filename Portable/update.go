package main

import (
	"archive/zip"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

const publicKey = "RGv9pQwnsjTigOvGT1qra/xrv68jupKYSsp12ar1rUs="
const releaseRoot = "https://github.com/WonGary/railway-atlas/releases/"
const manifestURL = releaseRoot + "latest/download/desktop-update.json"
const maxArchive = 240 << 20

type artifact struct {
	Name   string
	Bytes  int64
	SHA256 string
}
type updateInfo struct {
	Version         string
	Build           int
	Portable, Patch artifact
	Base            string
	Tree            string
	Schema          int
}
type envelope struct{ Payload, Signature []byte }
type portableSite struct{ root, version string }
type updates struct {
	site atomic.Pointer[portableSite]
	mu   sync.Mutex
	base string
}

var versionID = regexp.MustCompile("^([0-9]{1,4})[.]([0-9]{1,3})[.]([0-9]{1,3})-([1-9][0-9]?)$")

func versionNumber(v string) int64 {
	m := versionID.FindStringSubmatch(v)
	if m == nil {
		return -1
	}
	var result int64
	for _, part := range m[1:] {
		n, _ := strconv.Atoi(part)
		result = result*1000 + int64(n)
	}
	return result
}
func (m updateInfo) id() string { return fmt.Sprintf("%s-%d", m.Version, m.Build) }
func signedManifest(data []byte, key ed25519.PublicKey) (updateInfo, error) {
	var env envelope
	var m updateInfo
	invalid := errors.New("更新签名或版本无效")
	if json.Unmarshal(data, &env) != nil || len(key) != ed25519.PublicKeySize || !ed25519.Verify(key, env.Payload, env.Signature) || json.Unmarshal(env.Payload, &m) != nil {
		return m, invalid
	}
	if m.Schema != 1 || versionNumber(m.id()) < 0 || versionNumber(m.Base) < 0 || versionNumber(m.Base) >= versionNumber(m.id()) || len(m.Tree) != 64 {
		return m, invalid
	}
	for file, suffix := range map[string]string{"full": "Web-PWA.zip", "patch": "Web-Update.zip"} {
		a := m.Portable
		if file == "patch" {
			a = m.Patch
		}
		if a.Name != "Railway-Atlas-"+m.Version+"-"+suffix || a.Bytes <= 0 || a.Bytes > maxArchive || len(a.SHA256) != 64 {
			return m, invalid
		}
	}
	return m, nil
}
func releaseFile(ctx context.Context, address string, limit int64, dest io.Writer) error {
	c := &http.Client{Timeout: 10 * time.Minute, CheckRedirect: func(r *http.Request, via []*http.Request) error {
		host := r.URL.Hostname()
		if len(via) > 5 || r.URL.Scheme != "https" || r.URL.User != nil || (host != "github.com" && host != "release-assets.githubusercontent.com" && host != "objects.githubusercontent.com") {
			return errors.New("更新来源无效")
		}
		return nil
	}}
	req, err := http.NewRequestWithContext(ctx, "GET", address, nil)
	if err != nil {
		return err
	}
	req.Header.Set("Cache-Control", "no-cache")
	res, err := c.Do(req)
	if err != nil {
		return errors.New("无法连接 GitHub，请稍后重试")
	}
	defer res.Body.Close()
	if res.StatusCode != 200 || res.ContentLength > limit {
		return errors.New("更新文件暂不可用")
	}
	n, err := io.Copy(dest, io.LimitReader(res.Body, limit+1))
	if err != nil || n > limit {
		return errors.New("更新文件下载不完整")
	}
	return nil
}
func manifest(ctx context.Context) (updateInfo, error) {
	var blob strings.Builder
	if err := releaseFile(ctx, manifestURL, 65536, &blob); err != nil {
		return updateInfo{}, err
	}
	key, _ := base64.StdEncoding.DecodeString(publicKey)
	return signedManifest([]byte(blob.String()), key)
}
func safeWebPath(name string) bool {
	return name != "" && filepath.IsLocal(name) && !strings.ContainsAny(name, "\\:\x00") &&
		filepath.ToSlash(filepath.Clean(name)) == name && !strings.HasPrefix(name, ".") && !strings.Contains(name, "/.")
}
func copyAsset(dest string, from io.Reader, size int64) error {
	if err := os.MkdirAll(filepath.Dir(dest), 0755); err != nil {
		return err
	}
	out, err := os.OpenFile(dest, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0644)
	if err != nil {
		return err
	}
	n, e := io.Copy(out, io.LimitReader(from, size+1))
	err = out.Close()
	if e != nil || n != size {
		return errors.New("资源长度不符")
	}
	return err
}

// Ledger paths are supplied only by a release whose digest has been verified.
// Never copy the user's other files into the served directory.
func expand(update, previous, stage string, m updateInfo, patch bool) error {
	z, e := zip.OpenReader(update)
	if e != nil {
		return e
	}
	defer z.Close()
	invalid := errors.New("更新包不完整或资源校验失败")
	files := map[string]*zip.File{}
	var ledger *zip.File
	for _, v := range z.File {
		if v.Name == "update-files.json" && patch && ledger == nil {
			ledger = v
			continue
		}
		if v.Name == "使用说明.txt" && !patch {
			continue
		}
		k, ok := strings.CutPrefix(v.Name, "Web/")
		if !ok || !safeWebPath(k) || !v.Mode().IsRegular() || files[k] != nil || v.UncompressedSize64 > 128<<20 {
			return invalid
		}
		files[k] = v
	}
	if patch {
		previous, e = filepath.EvalSymlinks(previous)
		if e != nil {
			return e
		}
	}
	list := map[string]string{}
	if patch {
		if ledger == nil || ledger.UncompressedSize64 > 3<<20 {
			return invalid
		}
		r, e := ledger.Open()
		if e != nil {
			return e
		}
		e = json.NewDecoder(io.LimitReader(r, 3<<20)).Decode(&list)
		r.Close()
		if e != nil {
			return invalid
		}
	} else {
		for k := range files {
			list[k] = ""
		}
	}
	if _, ok := list["index.html"]; !ok || len(list) > 15000 {
		return invalid
	}
	var total int64
	hashes := map[string]string{}
	for k, expected := range list {
		if !safeWebPath(k) {
			return invalid
		}
		var in io.ReadCloser
		var size int64
		if v := files[k]; v != nil {
			size = int64(v.UncompressedSize64)
			in, e = v.Open()
			delete(files, k)
		} else {
			source := filepath.Join(previous, filepath.FromSlash(k))
			resolved, err := filepath.EvalSymlinks(source)
			if err != nil || resolved != source {
				return invalid
			}
			info, err := os.Lstat(source)
			if err != nil || !info.Mode().IsRegular() {
				return invalid
			}
			size = info.Size()
			in, e = os.Open(source)
		}
		if e != nil {
			return e
		}
		total += size
		if size > 128<<20 || total > 600<<20 {
			in.Close()
			return invalid
		}
		h := sha256.New()
		e = copyAsset(filepath.Join(stage, filepath.FromSlash(k)), io.TeeReader(in, h), size)
		in.Close()
		if e != nil {
			return e
		}
		hashes[k] = hex.EncodeToString(h.Sum(nil))
		if patch && hashes[k] != expected {
			return invalid
		}
	}
	if len(files) != 0 {
		return invalid
	}
	raw, e := json.Marshal(hashes)
	if e != nil || fmt.Sprintf("%x", sha256.Sum256(raw)) != m.Tree {
		return invalid
	}
	return nil
}
func (u *updates) install(ctx context.Context, m updateInfo) error {
	active := u.site.Load()
	if versionNumber(m.id()) <= versionNumber(active.version) {
		return errors.New("当前已是最新版本")
	}
	parent := filepath.Join(u.base, ".railway-updates")
	if err := os.MkdirAll(parent, 0700); err != nil {
		return err
	}
	if info, err := os.Lstat(parent); err != nil || !info.IsDir() {
		return errors.New("更新目录不可用")
	}
	tmp, err := os.MkdirTemp(parent, "stage-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(tmp)
	stage := filepath.Join(tmp, "Web")
	try := func(patch bool) error {
		payload := filepath.Join(tmp, "bundle.zip")
		file := m.Portable
		if patch {
			file = m.Patch
		}
		f, err := os.Create(payload)
		if err != nil {
			return err
		}
		h := sha256.New()
		addr := releaseRoot + "download/web-v" + m.Version + "-build" + strconv.Itoa(m.Build) + "/" + file.Name
		err = releaseFile(ctx, addr, file.Bytes, io.MultiWriter(f, h))
		closeErr := f.Close()
		if err != nil {
			return err
		}
		info, err := os.Stat(payload)
		if err != nil || closeErr != nil || info.Size() != file.Bytes || hex.EncodeToString(h.Sum(nil)) != file.SHA256 {
			return errors.New("更新包校验失败")
		}
		return expand(payload, active.root, stage, m, patch)
	}
	if active.version == m.Base {
		err = try(true)
		if err != nil && ctx.Err() == nil {
			if err = os.RemoveAll(stage); err != nil {
				return err
			}
			err = try(false)
		}
	} else {
		err = try(false)
	}
	if err != nil {
		return err
	}
	if ctx.Err() != nil {
		return ctx.Err()
	}
	return u.activate(stage, tmp, parent, m.id())
}

// A unique directory allows an interrupted install to be retried safely.
// The active file is committed last, leaving the old content intact until then.
func (u *updates) activate(stage, tmp, parent, id string) error {
	dest, err := os.MkdirTemp(parent, "release-")
	if err != nil {
		return err
	}
	root := filepath.Join(dest, "Web")
	if err = os.Rename(stage, root); err != nil {
		os.Remove(dest)
		return err
	}
	ptr := filepath.Join(tmp, "active")
	if err = os.WriteFile(ptr, []byte(id+"\n"+filepath.Base(dest)), 0600); err == nil {
		err = os.Rename(ptr, filepath.Join(parent, "active"))
	}
	if err != nil {
		os.RemoveAll(dest)
		return err
	}
	u.site.Store(&portableSite{root, id})
	return nil
}
func newUpdates(root string) *updates {
	u := &updates{base: filepath.Dir(root)}
	active := &portableSite{root, bundledVersion}
	parent := filepath.Join(u.base, ".railway-updates")
	if b, e := os.ReadFile(filepath.Join(parent, "active")); e == nil {
		id, sub, ok := strings.Cut(string(b), "\n")
		if ok && versionNumber(id) > versionNumber(bundledVersion) && regexp.MustCompile("^release-[0-9]+$").MatchString(sub) {
			next := filepath.Join(parent, sub, "Web")
			if info, e := os.Stat(filepath.Join(next, "index.html")); e == nil && info.Mode().IsRegular() {
				active = &portableSite{next, id}
			}
		}
	}
	u.site.Store(active)
	return u
}
func (u *updates) handle(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Type", "application/json")
	reply := func(message string, latest string, ok bool) {
		json.NewEncoder(w).Encode(map[string]any{"message": message, "latest": latest, "current": u.site.Load().version, "ok": ok})
	}
	if r.Method != "POST" || r.Header.Get("Origin") != "http://"+r.Host || r.Header.Get("X-Atlas-Update") != "1" || r.ContentLength != 0 {
		http.Error(w, "local action only", 403)
		return
	}
	if !u.mu.TryLock() {
		reply("正在更新，请稍候", "", false)
		return
	}
	defer u.mu.Unlock()
	m, e := manifest(r.Context())
	if e != nil {
		reply(e.Error(), "", false)
		return
	}
	if versionNumber(m.id()) <= versionNumber(u.site.Load().version) {
		reply("当前已是最新版本", "", true)
		return
	}
	if r.URL.Path == "/desktop/check" {
		reply("可更新到 "+m.id(), m.id(), true)
		return
	}
	if r.URL.Query().Get("version") != m.id() {
		reply("版本已变化，请重新检查", "", false)
		return
	}
	if e = u.install(r.Context(), m); e != nil {
		reply("更新未完成，已保留当前版本。请检查网络、目录权限和可用空间。", "", false)
		return
	}
	reply("更新已校验，正在重新载入。", "", true)
}
