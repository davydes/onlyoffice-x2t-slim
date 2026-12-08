package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/xml"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"syscall"
	"time"
)

const (
	maxUploadBytes = 100 << 20
	maxX2tOutput   = 64 << 10
	maxLogOutput   = 2 << 10
	maxLogName     = 256
	renderTimeout  = 5 * time.Minute
	shutdownGrace  = 30 * time.Second
)

var (
	logger = slog.New(slog.NewTextHandler(os.Stdout, &slog.HandlerOptions{Level: slog.LevelInfo}))

	version   = getenv("VERSION", "dev")
	dsVersion = getenv("DS_VERSION", "unknown")
	dsRoot    = getenv("DS_ROOT", "/var/www/onlyoffice/documentserver")
	x2tBin    = dsRoot + "/server/FileConverter/bin"
	x2tCmd    = x2tBin + "/x2t"
	sdkjsDir  = dsRoot + "/sdkjs"
	fontDir   = dsRoot + "/core-fonts"
	allFonts  = x2tBin + "/AllFonts.js"
)

func getenv(key, fallback string) string {
	if value := os.Getenv(key); value != "" {
		return value
	}
	return fallback
}

func envOrUnset(key string) string {
	return getenv(key, "unset")
}

func truncate(s string, limit int) string {
	if len(s) <= limit {
		return s
	}
	return s[:limit] + "..."
}

func requestID(r *http.Request) string {
	if id := strings.TrimSpace(r.Header.Get("X-Request-ID")); id != "" && len(id) <= 64 {
		return id
	}
	var b [8]byte
	if _, err := rand.Read(b[:]); err != nil {
		return fmt.Sprintf("%x", time.Now().UnixNano())
	}
	return fmt.Sprintf("%x", b)
}

func fail(w http.ResponseWriter, log *slog.Logger, status int, msg string, start time.Time) {
	msg = truncate(msg, maxLogOutput)
	log.Warn("request failed",
		"status", status,
		"total_ms", time.Since(start).Milliseconds(),
		"error", msg,
	)
	http.Error(w, msg, status)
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

func convert(w http.ResponseWriter, r *http.Request, field string, log *slog.Logger, start time.Time) {
	dir, err := os.MkdirTemp("", "x2t-")
	if err != nil {
		fail(w, log, http.StatusInternalServerError, err.Error(), start)
		return
	}
	defer os.RemoveAll(dir)

	r.Body = http.MaxBytesReader(w, r.Body, maxUploadBytes)
	file, header, err := r.FormFile(field)
	if err != nil && field != "file" {
		file, header, err = r.FormFile("file")
	}
	if err != nil {
		fail(w, log, http.StatusBadRequest, err.Error(), start)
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
		fail(w, log, http.StatusInternalServerError, err.Error(), start)
		return
	}
	written, err := io.Copy(dst, file)
	if err != nil {
		dst.Close()
		fail(w, log, http.StatusInternalServerError, err.Error(), start)
		return
	}
	dst.Close()

	log.Info("upload",
		"file", truncate(header.Filename, maxLogName),
		"ext", ext,
		"bytes", written,
	)

	task := filepath.Join(dir, "task.xml")
	if err := os.WriteFile(task, []byte(taskXML(in, out)), 0o644); err != nil {
		fail(w, log, http.StatusInternalServerError, err.Error(), start)
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), renderTimeout)
	defer cancel()

	var output limitedBuffer
	output.limit = maxX2tOutput

	cmd := exec.CommandContext(ctx, x2tCmd, task)
	cmd.Dir = x2tBin
	cmd.Env = append(os.Environ(), "LD_LIBRARY_PATH="+x2tBin)
	cmd.Stdout = &output
	cmd.Stderr = &output

	renderStart := time.Now()
	err = cmd.Run()
	renderDur := time.Since(renderStart)

	if err != nil {
		fail(w, log, http.StatusInternalServerError, fmt.Sprintf("x2t: %v: %s", err, output.String()), start)
		return
	}

	rssKB := int64(0)
	if cmd.ProcessState != nil {
		if usage, ok := cmd.ProcessState.SysUsage().(*syscall.Rusage); ok {
			rssKB = usage.Maxrss
		}
	}

	pdf, err := os.Open(out)
	if err != nil {
		fail(w, log, http.StatusInternalServerError, err.Error(), start)
		return
	}
	defer pdf.Close()

	w.Header().Set("Content-Type", "application/pdf")
	w.Header().Set("Content-Disposition", `attachment; filename="converted.pdf"`)
	sent, err := io.Copy(w, pdf)
	if err != nil {
		log.Warn("response write failed", "error", err.Error(), "sent", sent)
		return
	}

	log.Info("response",
		"status", http.StatusOK,
		"pdf_bytes", sent,
		"render_ms", renderDur.Milliseconds(),
		"total_ms", time.Since(start).Milliseconds(),
		"x2t_rss_mb", rssKB/1024,
	)
}

func convertHandler(sem chan struct{}, field string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		id := requestID(r)
		log := logger.With("id", id, "path", r.URL.Path, "remote", r.RemoteAddr)
		w.Header().Set("X-Request-ID", id)

		if r.Method != http.MethodPost {
			log.Warn("method not allowed", "method", r.Method)
			http.Error(w, "POST only", http.StatusMethodNotAllowed)
			return
		}
		waitStart := time.Now()
		select {
		case sem <- struct{}{}:
			defer func() { <-sem }()
		case <-r.Context().Done():
			log.Warn("request canceled while queued", "queued_ms", time.Since(waitStart).Milliseconds())
			http.Error(w, "request canceled", http.StatusServiceUnavailable)
			return
		}
		log.Info("request", "queued_ms", time.Since(waitStart).Milliseconds())
		convert(w, r, field, log, start)
	}
}

func main() {
	started := time.Now()
	sem := make(chan struct{}, 2)

	http.HandleFunc("/convert", convertHandler(sem, "file"))
	http.HandleFunc("/cool/convert-to/pdf", convertHandler(sem, "data"))

	http.HandleFunc("/health", func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
	})

	addr := getenv("ADDR", ":8080")
	srv := &http.Server{
		Addr:              addr,
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       5 * time.Minute,
		WriteTimeout:      10 * time.Minute,
		IdleTimeout:       60 * time.Second,
	}

	logger.Info("startup",
		"version", version,
		"ds_version", dsVersion,
		"go", runtime.Version(),
		"pid", os.Getpid(),
		"addr", addr,
		"ds_root", dsRoot,
		"x2t", x2tCmd,
		"slots", cap(sem),
		"max_upload_mb", maxUploadBytes>>20,
		"render_timeout_s", int(renderTimeout/time.Second),
		"x2t_memory_limit", envOrUnset("X2T_MEMORY_LIMIT"),
		"custom_fonts", envOrUnset("CUSTOM_FONTS_DIR"),
	)

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM)

	serveErr := make(chan error, 1)
	go func() { serveErr <- srv.ListenAndServe() }()

	select {
	case err := <-serveErr:
		if err != nil && err != http.ErrServerClosed {
			logger.Error("server failed", "error", err.Error())
			os.Exit(1)
		}
	case sig := <-sigCh:
		logger.Info("shutdown",
			"signal", sig.String(),
			"in_flight", len(sem),
			"uptime_s", int(time.Since(started)/time.Second),
		)
		ctx, cancel := context.WithTimeout(context.Background(), shutdownGrace)
		defer cancel()
		if err := srv.Shutdown(ctx); err != nil {
			logger.Error("shutdown timeout", "error", err.Error())
		}
		<-serveErr
	}

	logger.Info("stopped", "uptime_s", int(time.Since(started)/time.Second))
}
