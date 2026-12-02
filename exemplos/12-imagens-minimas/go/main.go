// Servidor HTTP mínimo em Go para comparar com a app Node.
// Compilado de forma estática, roda numa imagem "scratch" (vazia).
package main

import (
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"os"
	"sync/atomic"
)

var visits atomic.Int64

func main() {
	// Sem shell nem wget na imagem, o próprio binário faz o health check.
	if len(os.Args) > 1 && os.Args[1] == "healthcheck" {
		resp, err := http.Get("http://127.0.0.1:3000/health")
		if err != nil || resp.StatusCode != http.StatusOK {
			os.Exit(1)
		}
		os.Exit(0)
	}

	http.HandleFunc("/health", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintln(w, `{"status":"ok"}`)
	})
	http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		hostname, _ := os.Hostname()
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		json.NewEncoder(w).Encode(map[string]any{
			"app":      "learn-docker-go",
			"message":  "Olá de uma imagem scratch!",
			"hostname": hostname,
			"visits":   visits.Add(1),
		})
	})

	log.Println("Ouvindo na porta 3000")
	log.Fatal(http.ListenAndServe(":3000", nil))
}
