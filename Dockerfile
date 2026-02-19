# Stage 1: Build the Go binary
FROM golang:1.24-alpine AS builder
WORKDIR /app
COPY main.go .
RUN CGO_ENABLED=0 go build -ldflags="-s -w" -o hello-world main.go

# Stage 2: Minimal runtime image
FROM scratch
COPY --from=builder /app/hello-world /hello-world
EXPOSE 8081
CMD ["/hello-world"]
