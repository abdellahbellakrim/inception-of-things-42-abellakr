# Part 3 Tutorial: K3d and Argo CD

In this part you build a small **GitOps** setup. A Kubernetes cluster runs inside Docker
(that's **K3d**). **Argo CD**, running in that cluster, watches a public GitHub repo. When
you change the app's version in that repo and push, Argo CD notices and updates the app
in the cluster on its own. You never run `kubectl apply` for the app yourself.

Everything here runs **directly on your Mac** (Apple Silicon), with Docker Desktop. No
extra VM.

By the end you will have, all in **this project repo**:

```
src/p3/
├── scripts/
│   ├── install.sh         # installs Docker Desktop, k3d, kubectl, argocd CLI
│   └── setup.sh           # cluster + namespaces + Argo CD + Application
└── confs/
    ├── application.yaml   # tells Argo CD what to watch and where to deploy
    └── app/               # what Argo CD deploys (the only folder it watches)
        ├── deployment.yaml    # image: wil42/playground:v1
        └── service.yaml
```

The repo must be **public** on GitHub and its name must contain a team login (Section 6).

Replace these placeholders everywhere:

| Placeholder     | Meaning                                         |
| --------------- | ----------------------------------------------- |
| `<login>`       | a 42 login from your team (required in the GitHub repo name) |
| `<github-user>` | your GitHub username                            |
| `<repo>`        | the repo's new name, e.g. `<login>-inception-of-things` |

## Contents

0. [Understand the pieces](#0-understand-the-pieces)
1. [Prepare your Mac](#1-prepare-your-mac)
2. [The app: wil42/playground](#2-the-app-wil42playground)
3. [Write install.sh](#3-write-installsh)
4. [Create the cluster by hand](#4-create-the-cluster-by-hand)
5. [Install Argo CD by hand](#5-install-argo-cd-by-hand)
6. [Add the app manifests and publish the repo](#6-add-the-app-manifests-and-publish-the-repo)
7. [Connect them: the Argo CD Application](#7-connect-them-the-argo-cd-application)
8. [Turn it into setup.sh](#8-turn-it-into-setupsh)
9. [The v1 → v2 test](#9-the-v1--v2-test)
10. [Troubleshooting](#10-troubleshooting)
11. [Defense rehearsal](#11-defense-rehearsal)

Do Sections 4, 5 and 7 **by hand first**, then put the commands into a script in Section 8.
If you write the script straight away and something fails, you won't know which step broke.

---

## 0. Understand the pieces

### K3s vs K3d

You'll be asked this at the defense, so make sure you can explain it in your own words.

- **K3s** is a small Kubernetes distribution. You install it **directly on a machine**
  (a VM or a physical server). In p1 and p2, K3s ran as a system service inside your
  Vagrant VMs, and each VM was a Kubernetes node.
- **K3d** ("K3s in Docker") is a tool that runs K3s **inside Docker containers**. Each
  Kubernetes node is a container. Making a cluster takes a few seconds, deleting it
  takes one command, and you can run several clusters on one machine. You need Docker
  for K3d to work.

The Kubernetes inside is the same K3s. What changes is where it runs: on a machine
(K3s) or in containers (K3d).

### GitOps and Argo CD

- **GitOps** means a Git repo is the **single source of truth** for what should run in the
  cluster. To change the cluster, you change the repo.
- **Argo CD** is a program that runs inside the cluster. Over and over, it:
  1. reads the manifests in your Git repo (the **desired** state),
  2. compares them with what is running in the cluster (the **live** state),
  3. if they differ (**OutOfSync**), applies the repo's version (**sync**).

### The subject's diagram, explained

```
 you (Host) ──push──▶ GitHub repo
                         │
                         │  Argo CD polls it (sync)
                         ▼
      ┌──────────── K3d cluster ─────────────┐
      │  namespace argocd: Argo CD           │
      │  namespace dev:    your app Pod ◀────┼── image pulled from Docker Hub
      └──────────────────────────────────────┘
                         │
 you (Host) ◀── curl localhost:8888
```

✅ **Checkpoint:** you can explain this diagram out loud without looking at it.

---

## 1. Prepare your Mac

### 1.1 Where is the VM?

The subject says the whole project runs in a virtual machine. On a Mac, Docker can't
run Linux containers natively, so **Docker Desktop runs a small Linux VM** behind the
scenes. Every container, including the k3d cluster, runs inside that VM. That's your
answer if an evaluator asks where the VM is for p3.

### 1.2 Docker Desktop settings

Open Docker Desktop → **Settings → Resources** and give it at least:

| Setting | Value | Why |
| ------- | ----- | --- |
| CPUs    | 4     | Argo CD runs about 7 pods |
| Memory  | 6 GB  | Argo CD + K3s (raise to 8–10 GB later for the GitLab bonus) |
| Disk    | 40 GB | images add up |

Your Mac has 24 GB RAM and 12 CPUs, so this is comfortable.

Then check **Settings → General**: "Use Rosetta for x86_64/amd64 emulation on Apple
Silicon" should be on. Section 2 explains why.

### 1.3 Network

If image pulls or DNS lookups fail later, turn off **Cloudflare WARP** first. Fix it on
the Mac, not in the project files.

✅ **Checkpoint:** Docker Desktop is running, and `docker run --rm hello-world` works.

---

## 2. The app: wil42/playground

You'll use the ready-made app from the subject:
[`wil42/playground`](https://hub.docker.com/r/wil42/playground) on Docker Hub.

- It listens on **port 8888**.
- It has two tags, **`v1`** and **`v2`**. They answer `{"status":"ok", "message": "v1"}`
  and `{"status":"ok", "message": "v2"}`.

You don't build anything. You just put `wil42/playground:v1` in your Deployment, and the
cluster pulls it from Docker Hub.

### The arm64 catch

Both tags are built **only for amd64** (Intel/AMD). Your Mac is **arm64** (Apple
Silicon). An arm64 CPU can't run amd64 programs directly. Without help, the container
crashes with `exec format error`.

Docker Desktop provides that help: it **emulates amd64** (with Rosetta, or QEMU as a
fallback). The emulation lives in Docker Desktop's Linux VM, so it applies to all
containers, including the ones k3d creates. It is slower than native, but more than fast
enough for this small app. You don't need to install anything.

Check it with plain Docker first:

```bash
docker run -d --name pg -p 8888:8888 wil42/playground:v1
sleep 3
curl localhost:8888        # {"status":"ok", "message": "v1"}
docker rm -f pg
```

Docker prints a warning that the image's platform (`linux/amd64`) doesn't match your
Mac's (`linux/arm64`). That's expected: it's the emulation at work.

This check doesn't prove the app also runs **inside the cluster**. That's the Section 7
checkpoint.

✅ **Checkpoint:** the `curl` above returns v1.

---

## 3. Write install.sh

The subject: "you must write a script to install all the necessary packages and tools
during your defense." This script runs **on your Mac** and uses
[Homebrew](https://brew.sh).

`src/p3/scripts/install.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail

if ! command -v brew >/dev/null 2>&1; then
  echo "Homebrew is required: https://brew.sh" >&2
  exit 1
fi

# --- Docker Desktop ---
if [ ! -d /Applications/Docker.app ]; then
  brew install --cask docker-desktop
fi

# --- k3d, kubectl, argocd CLI ---
for tool in k3d kubectl argocd; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    brew install "$tool"
  fi
done

# --- Start Docker Desktop and wait for it ---
if ! docker info >/dev/null 2>&1; then
  open -a Docker
  echo "Waiting for Docker Desktop to start..."
  until docker info >/dev/null 2>&1; do sleep 2; done
fi

echo "All tools are installed and Docker is running."
```

What each part does:

- **`set -euo pipefail`**: stop at the first failed command instead of carrying on broken.
- **`if ! command -v ...`**: skip what is already installed, so running the script twice is
  safe. (Your k3d and Docker CLI weren't installed with Homebrew; the script leaves them
  alone because they're already on your `PATH`.)
- **`brew install kubectl`**: Homebrew's formula is called `kubernetes-cli`; `kubectl` is
  an alias for it.
- **`open -a Docker` + `until docker info`**: Docker Desktop is a Mac app, not a service.
  The script starts it and waits until the Docker daemon answers.

On the very first launch, Docker Desktop shows a license screen you have to accept by
hand. Do that once before the defense.

Run it:

```bash
chmod +x src/p3/scripts/install.sh
./src/p3/scripts/install.sh
```

✅ **Checkpoint:**

```bash
docker run --rm hello-world
k3d version
kubectl version --client
argocd version --client
```

---

## 4. Create the cluster by hand

```bash
k3d cluster create iot -p "8888:8888@loadbalancer" --wait
```

- **`iot`** is the cluster name.
- **`-p "8888:8888@loadbalancer"`** maps port 8888 of your Mac to port 8888 of k3d's
  load balancer container. That's how `curl localhost:8888` will reach your app. Ports
  can only be mapped when the cluster is **created**, so get this right now.
- **`--wait`** returns only when the cluster is ready.

Look at what k3d made:

```bash
docker ps
```

You'll see `k3d-iot-server-0` (the K3s node, running as a container) and
`k3d-iot-serverlb` (an nginx container that forwards ports into the cluster). k3d also
added the cluster to `~/.kube/config` and switched to it, so `kubectl` already talks to
it:

```bash
kubectl config current-context     # k3d-iot
kubectl get nodes
```

Now the two namespaces from the subject:

```bash
kubectl create namespace argocd
kubectl create namespace dev
```

A **namespace** is a folder inside the cluster: it groups resources so Argo CD's
things and your app's things stay separate.

✅ **Checkpoint:** `kubectl get nodes` shows `k3d-iot-server-0   Ready`, and
`kubectl get ns` lists `argocd` and `dev`.

---

## 5. Install Argo CD by hand

```bash
kubectl apply -n argocd --server-side --force-conflicts \
  -f https://raw.githubusercontent.com/argoproj/argo-cd/v3.6.4/manifests/install.yaml
```

- This one file has everything Argo CD needs: its CRDs (new resource types like
  `Application`), Deployments, Services and RBAC.
- **`--server-side`** is what the Argo CD docs ask for: its CRDs are too large for a
  normal `kubectl apply`.
- The URL has a **pinned version** (`v3.6.4`), not `stable`, so it can't change on
  defense day.

Wait until it is running:

```bash
kubectl wait -n argocd --for=condition=available deployment --all --timeout=300s
kubectl rollout status -n argocd statefulset/argocd-application-controller --timeout=300s
kubectl get pods -n argocd
```

The application controller is a StatefulSet, not a Deployment, so the first command
doesn't cover it. That's why there's a second one.

### Open the UI

Get the admin password:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d; echo
```

Expose the UI (this command keeps running; leave it in its own terminal tab):

```bash
kubectl port-forward svc/argocd-server -n argocd 8080:443
```

Open `https://localhost:8080`, accept the self-signed certificate warning, and log in as
`admin` with the password above.

✅ **Checkpoint:** you are logged in to the Argo CD UI. It has no applications yet.

---

## 6. Add the app manifests and publish the repo

The app's manifests live in this same project repo, in their own folder:
`src/p3/confs/app/`. Argo CD will watch **only that folder**. That's why
`application.yaml` sits one level up: Argo CD shouldn't manage its own Application.

From the project root:

```bash
mkdir -p src/p3/confs/app
```

`src/p3/confs/app/deployment.yaml`:

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: playground
  namespace: dev
spec:
  replicas: 1
  selector:
    matchLabels:
      app: playground
  template:
    metadata:
      labels:
        app: playground
    spec:
      containers:
        - name: playground
          image: wil42/playground:v1
          ports:
            - containerPort: 8888
```

`src/p3/confs/app/service.yaml`:

```yaml
apiVersion: v1
kind: Service
metadata:
  name: playground
  namespace: dev
spec:
  type: LoadBalancer
  selector:
    app: playground
  ports:
    - port: 8888
      targetPort: 8888
```

Why **LoadBalancer**? K3s has a small built-in load balancer (ServiceLB). It opens
port 8888 on the node for this Service. The k3d load balancer from Section 4 forwards
your Mac's port 8888 to that node port. The whole path:

```
curl localhost:8888 (Mac)
  → k3d-iot-serverlb container :8888
    → node k3d-iot-server-0 :8888 (ServiceLB)
      → Service playground :8888
        → Pod :8888
```

### 6.1 Test the manifests by hand once

```bash
kubectl apply -f src/p3/confs/app/
kubectl get pods -n dev -w          # wait for Running, then Ctrl+C
curl localhost:8888                 # {"status":"ok", "message": "v1"}
```

If the pod reaches Running and `curl` answers, amd64 emulation works inside k3d too.

Then **remove it**. From now on Argo CD deploys the app, not you:

```bash
kubectl delete -f src/p3/confs/app/
```

### 6.2 Prepare the repo for going public

Argo CD reads the repo without credentials, so it must be **public**. Everything in it
becomes visible, **including the git history**. Before you flip it:

- **`k8s-lab/kubeconfig`** holds a client certificate and private key for your old lab
  cluster. Remove it, from the history too.
- **`notes/Kubernetes Made Easy.pdf`** looks like a published book. Don't publish it.
  Remove it from the history too.
- Look through `notes/` and `docs/` and decide what else you're happy to share.

Deleting a file in a new commit is **not enough**: it stays in older commits. Either
rewrite the history (for example with `git filter-repo --path <file> --invert-paths`,
then force-push), or keep those files out of the public repo from the start.

### 6.3 Rename, publish, push

1. On GitHub: repo **Settings → General → Repository name** → `<repo>` (it must contain
   `<login>`).
2. Point your local remote at the new name:
   ```bash
   git remote set-url origin git@github.com:<github-user>/<repo>.git
   ```
3. Commit and push the new files:
   ```bash
   git add src/p3
   git commit -m "p3: app manifests (v1)"
   git push
   ```
4. On GitHub: **Settings → General → Danger Zone → Change visibility → Public**.

✅ **Checkpoint:** the manifests work by hand, and
`https://github.com/<github-user>/<repo>/tree/main/src/p3/confs/app` opens in a private
browser window (proof that it's public).

---

## 7. Connect them: the Argo CD Application

An **Application** is an Argo CD resource that says: "watch *this path* of *this repo*,
and keep *this namespace* matching it."

`src/p3/confs/application.yaml`:

```yaml
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: playground
  namespace: argocd          # Applications always live in Argo CD's namespace
spec:
  project: default
  source:
    repoURL: https://github.com/<github-user>/<repo>.git
    targetRevision: HEAD     # the latest commit of the default branch
    path: src/p3/confs/app   # only this folder is deployed
  destination:
    server: https://kubernetes.default.svc   # "this same cluster"
    namespace: dev
  syncPolicy:
    automated:
      prune: true            # delete things you removed from Git
      selfHeal: true         # undo changes made by hand in the cluster
```

Apply it:

```bash
kubectl apply -f src/p3/confs/application.yaml
```

Watch it work:

```bash
kubectl get applications -n argocd     # SYNC STATUS / HEALTH STATUS
kubectl get pods -n dev -w
```

In the UI, click the `playground` card. You'll see the tree:
Application → Deployment → ReplicaSet → Pod, plus the Service.

### Try selfHeal

```bash
kubectl delete deployment playground -n dev
kubectl get pods -n dev -w
```

Argo CD sees that the live state no longer matches Git and recreates the Deployment.
This is a good thing to show during the defense.

✅ **Checkpoint:** the app is **Synced** and **Healthy**, `kubectl get pods -n dev` shows
one Running pod, and `curl localhost:8888` returns `{"status":"ok", "message": "v1"}`.

---

## 8. Turn it into setup.sh

Now that every step works, put them in one script.

`src/p3/scripts/setup.sh`:

```bash
#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CONFS="$SCRIPT_DIR/../confs"
CLUSTER="iot"
ARGOCD_VERSION="v3.6.4"

echo "==> Creating the k3d cluster"
if ! k3d cluster get "$CLUSTER" >/dev/null 2>&1; then
  k3d cluster create "$CLUSTER" -p "8888:8888@loadbalancer" --wait
fi

echo "==> Creating namespaces"
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl create namespace dev    --dry-run=client -o yaml | kubectl apply -f -

echo "==> Installing Argo CD ${ARGOCD_VERSION}"
kubectl apply -n argocd --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/install.yaml"
kubectl wait -n argocd --for=condition=available deployment --all --timeout=300s
kubectl rollout status -n argocd statefulset/argocd-application-controller --timeout=300s

echo "==> Creating the Argo CD Application"
kubectl apply -f "$CONFS/application.yaml"

echo
echo "Argo CD admin password:"
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
echo
echo "UI:  kubectl port-forward svc/argocd-server -n argocd 8080:443  ->  https://localhost:8080"
echo "App: curl localhost:8888   (give it a minute to sync)"
```

Notes:

- **`kubectl create ... --dry-run=client -o yaml | kubectl apply -f -`** creates the
  namespace, or does nothing if it already exists. A plain `kubectl create namespace`
  fails the second time and `set -e` would stop the script.
- **`SCRIPT_DIR`** lets you run the script from any folder.

Test it from zero:

```bash
k3d cluster delete iot
./src/p3/scripts/setup.sh
```

✅ **Checkpoint:** after one run of `setup.sh` on a deleted cluster, `curl localhost:8888`
returns v1 without you typing anything else.

---

## 9. The v1 → v2 test

This is what the evaluator will ask you to do.

### 9.1 Before

```bash
kubectl get pods -n dev
curl localhost:8888                   # "message": "v1"
```

### 9.2 Change the version in GitHub

In your project repo (the one Argo CD watches):

```bash
cd ~/Desktop/inception-of-things-42           # your project repo
sed -i '' 's/:v1/:v2/' src/p3/confs/app/deployment.yaml    # macOS sed needs ''
grep image src/p3/confs/app/deployment.yaml                # wil42/playground:v2
git commit -m "v2" src/p3/confs/app/deployment.yaml   # commit only this file
git push
```

### 9.3 Let Argo CD pick it up

Argo CD checks the repo about every **3 minutes**. You don't have to wait during the
defense. Either click **Refresh** in the UI, or:

```bash
kubectl -n argocd annotate application playground \
  argocd.argoproj.io/refresh=normal --overwrite
```

Watch the old pod being replaced:

```bash
kubectl get pods -n dev -w
```

### 9.4 After

```bash
curl localhost:8888                   # "message": "v2"
```

In the UI, the application's **Images** field now shows `wil42/playground:v2`.

✅ **Checkpoint:** do v1 → v2 → v1 at least once. If the evaluator asks to go back, you
know it works.

---

## 10. Troubleshooting

| Symptom | Likely cause | Check / fix |
| ------- | ------------ | ----------- |
| `Cannot connect to the Docker daemon` | Docker Desktop isn't running | `open -a Docker`, wait for `docker info` to succeed |
| Pod `ImagePullBackOff` | typo in the image name or tag | `kubectl describe pod -n dev <pod>` → Events |
| Pod `CrashLoopBackOff`, logs say `exec format error` | amd64 emulation is off | Docker Desktop → Settings → General → turn on Rosetta, restart Docker, recreate the cluster |
| Application stuck **Unknown**, "repository not found" | GitHub repo is private or URL is wrong | open the repoURL in a private browser window |
| Application **OutOfSync** for a long time | Argo CD hasn't polled yet | click Refresh, or the annotate command in 9.3 |
| `curl localhost:8888` refused | Service not `LoadBalancer`, wrong port, or cluster made without `-p` | `kubectl get svc -n dev`; recreate the cluster with the `-p` flag |
| `k3d cluster create` fails: port 8888 already in use | something else on your Mac uses 8888 (e.g. the `pg` test container) | `lsof -i :8888`, stop it |
| Argo CD pods `Pending` | Docker Desktop is short on memory/CPU | `kubectl describe pod -n argocd <pod>`; raise Docker Desktop resources |
| Image pulls time out, DNS errors | Cloudflare WARP | turn WARP off; don't change the project files |
| `kubectl` talks to the wrong cluster | another kubeconfig context is active | `kubectl config use-context k3d-iot` |

Useful commands at any time:

```bash
kubectl get all -n dev
kubectl describe application playground -n argocd
kubectl logs -n dev deploy/playground
kubectl get events -n dev --sort-by=.lastTimestamp
```

---

## 11. Defense rehearsal

### 11.1 Run everything from a clean state

```bash
k3d cluster delete iot
./src/p3/scripts/install.sh
./src/p3/scripts/setup.sh
```

Time it so you know how long to expect on the day. Also try it once with Docker Desktop
quit beforehand, to check that `install.sh` starts it and waits correctly.

### 11.2 Demo order

1. Show `src/p3/scripts/` and `src/p3/confs/`, and explain each file in one sentence.
2. `kubectl get ns` → `argocd` and `dev`.
3. `kubectl get pods -n argocd` and `kubectl get pods -n dev`.
4. Argo CD UI → the `playground` app, Synced + Healthy, repo URL and path.
5. `curl localhost:8888` → v1.
6. Change v1 → v2 on GitHub, push, Refresh, `curl` → v2.
7. Optional: delete the Deployment and let selfHeal bring it back.

### 11.3 Questions to have answers for

- **What's the difference between K3s and K3d?** (Section 0)
- **Where is the VM?** Docker Desktop runs a Linux VM; k3d's containers run inside it.
- **What is Argo CD, and what is GitOps?** Git is the source of truth; Argo CD makes the
  cluster match it.
- **Why two namespaces?** To separate the tool (Argo CD) from the workload (your app).
- **What do `prune` and `selfHeal` do?** Prune removes what you deleted from Git. Self-heal
  undoes manual changes in the cluster.
- **How does `curl localhost:8888` reach the pod?** The path in Section 6.
- **How does an amd64-only image run on an arm64 Mac?** Docker Desktop emulates amd64
  (Rosetta/QEMU) inside its Linux VM.
- **Why is the app in the same repo as p3?** The subject lets you organize the repo freely.
  The only rules: it is public, and its name contains a team login. Argo CD watches only `src/p3/confs/app`.
- **Why are p1/p2/p3 under `src/`?** Have your one-line answer ready; the subject asks for
  them at the root.

### 11.4 Clean up

```bash
k3d cluster delete iot
```

That removes the whole cluster (all its containers) in a few seconds. That's one of
the main advantages of K3d over K3s on a VM.
