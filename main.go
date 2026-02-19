package main

import (
	"fmt"
	"net/http"
)

func main() {
	http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintf(w, "Go Web Hello World!\n")
	})
	fmt.Println("Server starting on port 8081...")
	http.ListenAndServe(":8081", nil)
}
