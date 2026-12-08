package main

import (
	"bytes"
	"context"
	"encoding/xml"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

const (
	maxUploadBytes = 100 << 20
	maxX2tOutput   = 64 << 10
)

var (
	dsRoot   = getenv("DS_ROOT", "/var/www/onlyoffice/documentserver")
	x2tBin   = dsRoot + "/server/FileConverter/bin"
	x2tCmd   = x2tBin + "/x2t"
	sdkjsDir = dsRoot + "/sdkjs"
	fontDir  = dsRoot + "/core-fonts"
	allFonts = x2tBin + "/AllFonts.js"
)

func getenv(key, fallback string) string {
	if value := os.Getenv(key); value != "" {
		return value
	}
	return fallback
}

type limitedBuffer struct {
	mu    sync.Mutex
	buf   bytes.Buffer
	limit int
}

func (b *limitedBuffer) Write(p []byte) (int, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	room := b.limit - b.buf.Len()
	if room <= 0 {
		return len(p), nil
	}
	if room > len(p) {
		room = len(p)
	}
	b.buf.Write(p[:room])
	return len(p), nil
}

func (b *limitedBuffer) String() string {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.buf.String()
}

func escape(s string) string {
	var b strings.Builder
	xml.EscapeText(&b, []byte(s))
	return b.String()
}

func taskXML(in, out string) string {
	return fmt.Sprintf(`<?xml version="1.0" encoding="utf-8"?>
<TaskQueueDataConvert>
<m_sFileFrom>%s</m_sFileFrom>
<m_sFileTo>%s</m_sFileTo>
<m_nFormatTo>513</m_nFormatTo>
<m_bIsNoBase64>true</m_bIsNoBase64>
<m_sFontDir>%s</m_sFontDir>
<m_sAllFontsPath>%s</m_sAllFontsPath>
<m_sThemeDir>%s</m_sThemeDir>
<m_sOverrideSdkJsPath>%s</m_sOverrideSdkJsPath>
</TaskQueueDataConvert>`, escape(in), escape(out), escape(fontDir), escape(allFonts),
		escape(filepath.Join(sdkjsDir, "slide", "themes")), escape(sdkjsDir))
}

func convert(w http.ResponseWriter, r *http.Request, field string) {
	dir, err := os.MkdirTemp("", "x2t-")
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	defer os.RemoveAll(dir)

	r.Body = http.MaxBytesReader(w, r.Body, maxUploadBytes)
	file, header, err := r.FormFile(field)
	if err != nil && field != "file" {
		file, header, err = r.FormFile("file")
	}
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	defer file.Close()

	ext := strings.ToLower(filepath.Ext(header.Filename))
	if ext == "" {
		ext = ".docx"
	}
	in := filepath.Join(dir, "in"+ext)
	out := filepath.Join(dir, "out.pdf")

	dst, err := os.Create(in)
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	if _, err := io.Copy(dst, file); err != nil {
		dst.Close()
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	dst.Close()

	task := filepath.Join(dir, "task.xml")
	if err := os.WriteFile(task, []byte(taskXML(in, out)), 0o644); err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 5*time.Minute)
	defer cancel()

	var output limitedBuffer
	output.limit = maxX2tOutput

	cmd := exec.CommandContext(ctx, x2tCmd, task)
	cmd.Dir = x2tBin
	cmd.Env = append(os.Environ(), "LD_LIBRARY_PATH="+x2tBin)
	cmd.Stdout = &output
	cmd.Stderr = &output
	if err := cmd.Run(); err != nil {
		http.Error(w, fmt.Sprintf("x2t: %v: %s", err, output.String()), http.StatusInternalServerError)
		return
	}

	pdf, err := os.Open(out)
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	defer pdf.Close()

	w.Header().Set("Content-Type", "application/pdf")
	w.Header().Set("Content-Disposition", `attachment; filename="converted.pdf"`)
	io.Copy(w, pdf)
}

func convertHandler(sem chan struct{}, field string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "POST only", http.StatusMethodNotAllowed)
			return
		}
		select {
		case sem <- struct{}{}:
			defer func() { <-sem }()
		case <-r.Context().Done():
			http.Error(w, "request canceled", http.StatusServiceUnavailable)
			return
		}
		convert(w, r, field)
	}
}

func main() {
	sem := make(chan struct{}, 2)

	http.HandleFunc("/convert", convertHandler(sem, "file"))
	http.HandleFunc("/cool/convert-to/pdf", convertHandler(sem, "data"))

	http.HandleFunc("/health", func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
	})

	srv := &http.Server{
		Addr:              getenv("ADDR", ":8080"),
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       5 * time.Minute,
		WriteTimeout:      10 * time.Minute,
		IdleTimeout:       60 * time.Second,
	}
	if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
		panic(err)
	}
}
