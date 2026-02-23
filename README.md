# E// SRE Hands-On Project MOP

**Environment:** macOS (Apple Silicon) · OrbStack VM · Ubuntu 22.04.5 LTS (arm64) · 8 vCPUs / 8GB RAM

---

## Task 0 : Environment Setup

Installed OrbStack as the hypervisor (VirtualBox doesn't support Apple Silicon properly):

```bash
brew install orbstack
```

Created the Ubuntu 22.04 VM:

```bash
orb create ubuntu:22.04 ers-lab
```

Installed and enabled SSH inside the VM:

```bash
sudo apt update && sudo apt install -y openssh-server
sudo passwd chris
```

SSH from host machine:

```bash
ssh chris@ers-lab.orb.local
```

**Guest machine IP:** `192.168.139.157` (found via `ip addr show` on eth0). Since OrbStack uses NAT networking, the VM sits on a private virtual network. The host can reach it through OrbStack's routing, but other devices on the local network cannot see it directly. With bridge networking, the VM would get an IP from the physical network and be reachable by any device, no port forwarding needed.

---

## Task 1 : Upgrade Operating System

Upgraded all system packages:

```bash
sudo apt update && sudo apt upgrade -y
```

Checked kernel version (`uname -r`): `6.17.8-orbstack-00308-g8f9c941121b1` —> this is OrbStack's custom kernel.

Installed the HWE kernel for 22.04 (version 6.8, backported from 24.04):

```bash
sudo apt install -y linux-generic-hwe-22.04
dpkg -l | grep linux-image
```

Output confirms `linux-image-6.8.0-100-generic` installed. OrbStack still boots its own kernel but the HWE packages are present on the system.

---

## Task 2 : Install Docker Engine

Installed from Docker's official repository (not the Ubuntu `docker.io` package):

```bash
sudo apt remove -y docker docker-engine docker.io containerd runc 2>/dev/null
sudo apt install -y ca-certificates curl gnupg

sudo install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg | sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg
sudo chmod a+r /etc/apt/keyrings/docker.gpg

echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" | sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
sudo apt update

sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo usermod -aG docker chris
```

Logged out and back in, then verified:

```bash
docker run hello-world
docker version
```

Docker Engine v29.2.1 (Community), containerd v2.2.1, runc v1.3.4.

**Component relationships:** `docker-ce-cli` is the client that sends commands to `docker-ce` (the daemon), which delegates container lifecycle operations to `containerd.io` (the low-level runtime). The CLI talks to the daemon over a Unix socket; containerd actually creates and manages the containers using runc.

---

## Task 3 : Install Gogs

Ran Gogs from Docker with a named volume for persistence:

```bash
docker run -d --name=gogs -p 3100:3000 -p 10022:22 -v gogs-data:/data gogs/gogs
```

Verified with `docker ps` (status: healthy) and `curl -I http://localhost:3100` (302 redirect to /install).

Accessed from host browser at `http://ers-lab.orb.local:3100` —> OrbStack handles routing from host to VM automatically, no extra port forwarding needed.

First-time configuration:

- Database: SQLite3
- Domain: `ers-lab.orb.local`
- SSH Port: `10022`
- HTTP Port: `3000`
- Application URL: `http://ers-lab.orb.local:3100/`
- Admin: `root` / `123456`

---

## Task 4 : Create Demo Repository

Created organization `demo` and repository `go-web-hello-world` through the Gogs web UI, initialised with a README.

Repo URL: `http://ers-lab.orb.local:3100/demo/go-web-hello-world`

Cloned inside the VM:

```bash
git clone http://localhost:3100/demo/go-web-hello-world.git
cd go-web-hello-world
git config user.name "root"
git config user.email "root@ers-lab.local"
```

---

## Task 5 : Install Kubernetes (Kind)

Installed Kind and kubectl:

```bash
curl -Lo ./kind https://kind.sigs.k8s.io/dl/v0.27.0/kind-linux-arm64
chmod +x ./kind && sudo mv ./kind /usr/local/bin/kind

curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/arm64/kubectl"
chmod +x kubectl && sudo mv kubectl /usr/local/bin/kubectl
```

Created a single-node cluster:

```bash
kind create cluster --name ers-lab
```

Verified:

```bash
kubectl cluster-info --context kind-ers-lab
kubectl get nodes -o wide
kubectl get pods -A
```

Single node `ers-lab-control-plane` running at `172.18.0.2`, all system pods healthy (etcd, apiserver, scheduler, controller-manager, coredns x2, kube-proxy, kindnet).

Checked in the kubeconfig:

```bash
cp ~/.kube/config kubeconfig
git add kubeconfig && git commit -m "Add kubeconfig" && git push origin master
```

---

## Task 6 : Go Web Application

Installed Go 1.24.0:

```bash
curl -LO https://go.dev/dl/go1.24.0.linux-arm64.tar.gz
sudo tar -C /usr/local -xzf go1.24.0.linux-arm64.tar.gz
echo 'export PATH=$PATH:/usr/local/go/bin' >> ~/.bashrc
source ~/.bashrc
```

Created `main.go`:

```go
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
```

Tested:

```bash
go run main.go &
curl http://localhost:8081
# Go Web Hello World!
kill %1
```

Committed and pushed to Gogs.

---

## Task 7 : Containerise the App

Created a multi-stage Dockerfile to keep the image small:

```dockerfile
# Stage 1: Build
FROM golang:1.24-alpine AS builder
WORKDIR /app
COPY main.go .
RUN CGO_ENABLED=0 go build -ldflags="-s -w" -o hello-world main.go

# Stage 2: Runtime
FROM scratch
COPY --from=builder /app/hello-world /hello-world
EXPOSE 8081
CMD ["/hello-world"]
```

Built, ran, tested:

```bash
docker build -t go-app:latest .
docker run -d --name go-app -p 8082:8081 go-app:latest
curl http://localhost:8082
# Go Web Hello World!
```

Image size: **7.42MB** (under the 10MB target). Using `scratch` as the base and stripping debug symbols with `-ldflags="-s -w"` keeps it minimal —> just the statically compiled binary, nothing else.

---

## Task 8 : Deploy in Kubernetes

Loaded the image into Kind (since Kind can't access local Docker images directly):

```bash
kind load docker-image go-app:latest --name ers-lab
```

Created `deployment.yaml` with a Deployment and NodePort Service:

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: go-web-hello-world
  labels:
    app: go-web-hello-world
spec:
  replicas: 1
  selector:
    matchLabels:
      app: go-web-hello-world
  template:
    metadata:
      labels:
        app: go-web-hello-world
    spec:
      containers:
      - name: go-web-hello-world
        image: go-app:latest
        imagePullPolicy: Never
        ports:
        - containerPort: 8081
---
apiVersion: v1
kind: Service
metadata:
  name: go-web-hello-world
spec:
  type: NodePort
  selector:
    app: go-web-hello-world
  ports:
  - port: 8081
    targetPort: 8081
    nodePort: 31080
```

`imagePullPolicy: Never` is required here since the image is loaded locally, not hosted on a registry.

```bash
kubectl apply -f deployment.yaml
curl http://172.18.0.2:31080
# Go Web Hello World!
```

---

## Task 9 : Kubernetes Dashboard

Installed dashboard v2.7.0:

```bash
kubectl apply -f https://raw.githubusercontent.com/kubernetes/dashboard/v2.7.0/aio/deploy/recommended.yaml
```

Patched the service to NodePort 31081:

```bash
kubectl -n kubernetes-dashboard patch svc kubernetes-dashboard --type='json' -p='[
  {"op": "replace", "path": "/spec/type", "value": "NodePort"},
  {"op": "replace", "path": "/spec/ports/0/nodePort", "value": 31081}
]'
```

Set up port forwarding for host access:

```bash
kubectl port-forward svc/kubernetes-dashboard 31081:443 -n kubernetes-dashboard --address 0.0.0.0 &
```

Accessible at `https://ers-lab.orb.local:31081` (accept the self-signed cert warning).

Created an admin ServiceAccount for login (`dashboard-admin.yaml`):

```yaml
apiVersion: v1
kind: ServiceAccount
metadata:
  name: admin-user
  namespace: kubernetes-dashboard
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: admin-user
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: cluster-admin
subjects:
- kind: ServiceAccount
  name: admin-user
  namespace: kubernetes-dashboard
```

```bash
kubectl apply -f dashboard-admin.yaml
kubectl -n kubernetes-dashboard create token admin-user
```

Token is used to log in via the dashboard UI.

---

## Task 10 : Build and Push Gogs Image

Copied all data from the running Gogs container — this includes the config (`gogs/conf/app.ini`), all git repositories, and SSH host keys:

```bash
docker cp gogs:/data ./gogs-data
```

Created a Dockerfile in the gogs-data directory:

```dockerfile
FROM gogs/gogs:latest
COPY . /data/
```

Built, tagged, and pushed to Docker Hub:

```bash
cd ~/gogs-data
docker build -t christopher95/gogs:v0.1 .
docker login -u christopher95
docker push christopher95/gogs:v0.1
```

Image: https://hub.docker.com/r/christopher95/gogs

**To pull and run:**

```bash
docker run -d --name gogs -p 3100:3000 -p 10022:22 christopher95/gogs:v0.1
```

Access at `http://localhost:3100` — login with `root` / `123456`. The `demo/go-web-hello-world` repo with all project files is already present. No initial setup required.
