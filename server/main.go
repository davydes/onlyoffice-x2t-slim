package main

import (
	"context"
	"encoding/xml"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

const (
	dsRoot   = "/var/www/onlyoffice/documentserver"
	x2tBin   = dsRoot + "/server/FileConverter/bin"
	x2tCmd   = x2tBin + "/x2t"
	sdkjsDir = dsRoot + "/sdkjs"
	fontDir  = dsRoot + "/core-fonts"
	allFonts = x2tBin + "/AllFonts.js"
)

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

func convert(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "POST only", http.StatusMethodNotAllowed)
		return
	}

	dir, err := os.MkdirTemp("", "x2t-")
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	defer os.RemoveAll(dir)

	file, header, err := r.FormFile("file")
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

	cmd := exec.CommandContext(ctx, x2tCmd, task)
	cmd.Dir = x2tBin
	cmd.Env = append(os.Environ(), "LD_LIBRARY_PATH="+x2tBin)
	if output, err := cmd.CombinedOutput(); err != nil {
		http.Error(w, fmt.Sprintf("x2t: %v: %s", err, output), http.StatusInternalServerError)
		return
	}

	pdf, err := os.Open(out)
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	defer pdf.Close()

	w.Header().Set("Content-Type", "application/pdf")
	io.Copy(w, pdf)
}

func main() {
	sem := make(chan struct{}, 2)
	http.HandleFunc("/convert", func(w http.ResponseWriter, r *http.Request) {
		sem <- struct{}{}
		defer func() { <-sem }()
		convert(w, r)
	})
	http.HandleFunc("/health", func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
	})
	if err := http.ListenAndServe(":8080", nil); err != nil {
		panic(err)
	}
}
