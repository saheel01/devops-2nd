# Lab Guide — Containers, Compose & IaC
### One 3-hour session · four modules · one application

> **Read the theory handout first (20 min).** Everything below assumes it.
> Every module ends with a **CHECKPOINT** — nobody moves on until their checkpoint passes.

---

## Before you start (pre-work — do this now if you haven't)

| # | Requirement | Verify with |
|---|---|---|
| 1 | Docker Engine + Compose plugin | `docker --version` and `docker compose version` |
| 2 | Docker daemon actually running | `docker run --rm hello-world` |
| 3 | Docker Hub account, logged in | `docker login` |
| 4 | VirtualBox + Vagrant (Module 4 only) | `vagrant --version` |
| 5 | The session kit unzipped | `ls starter/app starter/web` |

Set your Docker Hub username once so you can paste commands verbatim:

```bash
export DH_USER=your-dockerhub-username     # bash/zsh
# $env:DH_USER="your-dockerhub-username"   # PowerShell
echo $DH_USER
```

**Working layout** — copy `starter/` to a working folder called `threetier`; that's where you build:

```bash
cp -r starter threetier && cd threetier
find . -type f
# ./app/app.py  ./app/requirements.txt  ./app/.dockerignore  ./web/nginx.conf
```

`solutions/` has every finished file. Use it if you get stuck or fall behind — **but type Module 1 yourself.**

---
---

# MODULE 1 — Docker fundamentals (40 min)
**Goal:** one image, built by you, running Flask under Gunicorn.

## 1.1 Look at what you're containerising (3 min)

```bash
cat app/app.py | head -30
cat app/requirements.txt
cat app/.dockerignore
```

Three things to notice, because they drive every decision that follows:

- Every setting comes from `os.environ` — nothing is hard-coded. That's what makes one image work in every environment.
- `/health` deliberately does **not** touch the database (liveness), `/ready` does (readiness).
- `connect()` retries. The app never assumes Postgres is already up.

## 1.2 Write the Dockerfile (10 min — type it, don't paste)

Create `app/Dockerfile`:

```dockerfile
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app

RUN apt-get update \
 && apt-get install -y --no-install-recommends curl \
 && rm -rf /var/lib/apt/lists/*

# dependencies BEFORE source code — this is the cache boundary
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY . .

RUN useradd --create-home --uid 1001 appuser \
 && chown -R appuser:appuser /app
USER appuser

EXPOSE 8000

HEALTHCHECK --interval=10s --timeout=3s --start-period=15s --retries=3 \
    CMD curl -fsS http://localhost:8000/health || exit 1

CMD ["gunicorn", \
     "--bind", "0.0.0.0:8000", \
     "--workers", "2", \
     "--threads", "4", \
     "--access-logfile", "-", \
     "--error-logfile", "-", \
     "app:app"]
```

Say out loud, for each line, *why*. If you can't, ask now:

- Why `-slim` and a pinned `3.12`?
- Why is `requirements.txt` copied separately?
- Why `--no-cache-dir`?
- Why `USER appuser` — and why does it come *after* `COPY`?
- Why `0.0.0.0` and not `127.0.0.1`?
- Why the JSON-array form of `CMD`?

## 1.3 Build (4 min)

```bash
cd app
docker build -t threetier-app:1.0 .
```

Watch the output: each step is a layer. Then inspect what you made:

```bash
docker images | grep threetier-app
docker history threetier-app:1.0        # layers, biggest first
docker inspect threetier-app:1.0 --format '{{json .Config}}' | python -m json.tool
```

## 1.4 Prove the cache (5 min — the highest-value 5 minutes today)

```bash
docker build -t threetier-app:1.0 .          # everything CACHED, ~1 second
echo "# a comment" >> app.py
docker build -t threetier-app:1.0 .          # pip install still CACHED
```

Now break it on purpose and feel the difference:

```bash
cp Dockerfile Dockerfile.bad
# In Dockerfile.bad, move `COPY . .` ABOVE the requirements lines.
docker build -f Dockerfile.bad -t app:bad .
echo "# another comment" >> app.py
time docker build -f Dockerfile.bad -t app:bad .    # pip runs again. Every time.
rm Dockerfile.bad
```

**Takeaway:** ordering isn't style, it's build time × every developer × every commit.

## 1.5 Run it (6 min)

```bash
docker run -d --name app -p 8000:8000 threetier-app:1.0
docker ps
docker logs app
```

There is no database yet, and that's the point — check the failure mode is clean:

```bash
curl -i localhost:8000/health     # 200 — process is alive
curl -i localhost:8000/ready      # 503 — cannot reach the DB, and says why
curl -i localhost:8000/           # 503 — degrades, does not crash
```

Poke around inside:

```bash
docker exec -it app sh
  ps aux            # gunicorn is PID 1 with 2 workers
  whoami            # appuser, not root
  env | sort | head
  exit

docker stats --no-stream
docker inspect app --format '{{.State.Health.Status}}'
```

## 1.6 Signals: graceful vs killed (3 min)

```bash
time docker stop app     # ~1s. Gunicorn got SIGTERM as PID 1 and exited cleanly.
docker rm app
```

Compare with shell form (this is the demo you'll remember):

```bash
docker run -d --name badstop --entrypoint /bin/sh threetier-app:1.0 \
  -c "gunicorn --bind 0.0.0.0:8000 app:app"
time docker stop badstop     # ~10s — sh swallowed the signal, Docker had to SIGKILL
docker rm badstop
```

## 1.7 Your turn: the web tier (7 min)

`web/nginx.conf` is given. Write `web/Dockerfile` yourself. Requirements:

- base `nginx:1.27-alpine`
- delete the stock `/etc/nginx/conf.d/default.conf`
- copy `nginx.conf` in as `/etc/nginx/conf.d/app.conf`
- `EXPOSE 80`
- a `HEALTHCHECK` hitting `/healthz` (hint: `wget -q -O /dev/null`)

```bash
cd ../web
docker build -t threetier-web:1.0 .
```

The build must succeed. Running it will **fail** for now — `nginx: host not found in upstream "app"` — because nginx resolves the `app` name at startup and there's no network yet. That error is Module 2's opening line.

### ✅ CHECKPOINT 1
```bash
docker images | grep threetier      # two images: -app:1.0 and -web:1.0
```
You can explain layer caching, `0.0.0.0`, and exec-form `CMD`.

---
---

# MODULE 2 — Networking, volumes, registry (45 min)
**Goal:** the full three-tier stack running, wired by hand, with persistent data — then pushed to Docker Hub.

Clean slate first:

```bash
cd ..                                    # back to threetier/
docker rm -f app web db 2>/dev/null
```

## 2.1 A user-defined network (4 min)

```bash
docker network create appnet
docker network ls
docker network inspect appnet
```

Prove why the default bridge won't do:

```bash
docker run -d --name t1 alpine sleep 300                  # default bridge
docker run -d --name t2 alpine sleep 300
docker exec t1 ping -c1 t2        # FAILS: bad address 't2' — no DNS here

docker run -d --name t3 --network appnet alpine sleep 300
docker run -d --name t4 --network appnet alpine sleep 300
docker exec t3 ping -c1 t4        # WORKS: name resolved by Docker DNS
docker exec t3 cat /etc/resolv.conf   # nameserver 127.0.0.11

docker rm -f t1 t2 t3 t4
```

## 2.2 Postgres with a named volume (7 min)

```bash
docker volume create pgdata
docker volume inspect pgdata

docker run -d --name db \
  --network appnet \
  -e POSTGRES_DB=appdb \
  -e POSTGRES_USER=appuser \
  -e POSTGRES_PASSWORD=devpassword \
  -v pgdata:/var/lib/postgresql/data \
  --restart unless-stopped \
  postgres:16-alpine

docker logs db | tail -5
docker exec db pg_isready -U appuser -d appdb
```

Note what is **not** there: no `-p`. The database has no host port. Nothing outside `appnet` can reach it.

```bash
docker exec -it db psql -U appuser -d appdb -c "\l"
```

## 2.3 The app tier, configured entirely by env vars (6 min)

```bash
docker run -d --name app \
  --network appnet \
  -e DB_HOST=db \
  -e DB_PORT=5432 \
  -e DB_NAME=appdb \
  -e DB_USER=appuser \
  -e DB_PASSWORD=devpassword \
  -e APP_ENV=manual-wiring \
  --restart unless-stopped \
  threetier-app:1.0

docker logs app
```

`DB_HOST=db` — a name, not an IP. Confirm the resolution yourself:

```bash
docker exec app getent hosts db
docker inspect db --format '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}'
```

Same address. Now the classic mistake, so you recognise it later:

```bash
docker run --rm --network appnet \
  -e DB_HOST=localhost -e DB_NAME=appdb -e DB_USER=appuser \
  -e DB_PASSWORD=devpassword threetier-app:1.0 \
  python -c "import app; print(app.connect())"
# Connection refused — inside this container, localhost is itself.
```

## 2.4 nginx in front (5 min)

```bash
docker run -d --name web \
  --network appnet \
  -p 8080:80 \
  --restart unless-stopped \
  threetier-web:1.0

docker ps
curl localhost:8080/healthz
curl -s localhost:8080/ | python -m json.tool
curl -s localhost:8080/ | python -m json.tool     # total_visits increments
```

One published port for three containers. Trace the path out loud: your browser → host :8080 → web:80 → `app_upstream` → app:8000 (gunicorn) → db:5432.

## 2.5 Prove ephemeral vs persistent (7 min)

Container filesystem — gone:

```bash
docker exec app sh -c "echo 'notes' > /tmp/scratch.txt && cat /tmp/scratch.txt"
docker rm -f app
docker run -d --name app --network appnet \
  -e DB_HOST=db -e DB_NAME=appdb -e DB_USER=appuser \
  -e DB_PASSWORD=devpassword -e APP_ENV=manual-wiring threetier-app:1.0
docker exec app cat /tmp/scratch.txt     # No such file. The writable layer died.
```

Volume — survives:

```bash
curl -s localhost:8080/ | python -c "import sys,json; print('visits:', json.load(sys.stdin)['total_visits'])"

docker rm -f db                       # DELETE the database container
docker volume ls                      # pgdata is still there

docker run -d --name db --network appnet \
  -e POSTGRES_DB=appdb -e POSTGRES_USER=appuser -e POSTGRES_PASSWORD=devpassword \
  -v pgdata:/var/lib/postgresql/data postgres:16-alpine

sleep 8
curl -s localhost:8080/ | python -c "import sys,json; print('visits:', json.load(sys.stdin)['total_visits'])"
# The count carried on. State lives in the volume, not the container.
```

> Try it without the volume later if you want the horror version: same steps, no `-v`, count resets to 1.

## 2.6 Push to Docker Hub (8 min)

```bash
docker login                     # use an access token, not your password

docker tag threetier-app:1.0 $DH_USER/threetier-app:1.0
docker tag threetier-web:1.0 $DH_USER/threetier-web:1.0
docker images | grep threetier   # note: same IMAGE ID, two names

docker push $DH_USER/threetier-app:1.0
docker push $DH_USER/threetier-web:1.0
```

Verify it's genuinely in the registry and not just cached locally:

```bash
docker rmi $DH_USER/threetier-app:1.0
docker pull $DH_USER/threetier-app:1.0
docker inspect $DH_USER/threetier-app:1.0 --format '{{index .RepoDigests 0}}'
```

Then open `hub.docker.com/r/$DH_USER/threetier-app` — check the tags tab.

**Before you push anything real:** `docker history` your image and confirm no secret ever appeared in a build layer.

### ✅ CHECKPOINT 2
```bash
curl -s localhost:8080/ | python -m json.tool     # 200, visits climbing
docker ps --format 'table {{.Names}}\t{{.Ports}}' # only web publishes a port
```
Your two images are on Docker Hub, and you can say why deleting `db` didn't lose data.

## 2.7 Now count the cost

Look at what you typed: four `docker run` commands, ~30 flags, an order you had to know, nothing written down, and none of it in version control. That's the problem Module 3 solves.

```bash
docker rm -f web app db
docker network rm appnet
# keep pgdata for now
```

---
---

# MODULE 3 — Docker Compose (35 min)
**Goal:** the identical stack from one file and one command, with real readiness ordering.

## 3.1 Write the file (10 min)

At the root of `threetier/`, create `docker-compose.yml`. Full annotated version is in `solutions/docker-compose.yml` — build it up section by section as a group:

```yaml
name: threetier

services:
  db:
    image: postgres:16-alpine
    environment:
      POSTGRES_DB: ${DB_NAME}
      POSTGRES_USER: ${DB_USER}
      POSTGRES_PASSWORD: ${DB_PASSWORD}
    volumes:
      - db_data:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U ${DB_USER} -d ${DB_NAME}"]
      interval: 5s
      timeout: 3s
      retries: 10
      start_period: 10s
    networks: [backend]
    restart: unless-stopped

  app:
    build: ./app
    image: ${DOCKERHUB_USER}/threetier-app:1.0
    environment:
      DB_HOST: db
      DB_PORT: "5432"
      DB_NAME: ${DB_NAME}
      DB_USER: ${DB_USER}
      DB_PASSWORD: ${DB_PASSWORD}
      APP_ENV: ${APP_ENV}
    depends_on:
      db:
        condition: service_healthy
    healthcheck:
      test: ["CMD", "curl", "-fsS", "http://localhost:8000/health"]
      interval: 10s
      timeout: 3s
      retries: 3
      start_period: 15s
    networks: [backend, frontend]
    restart: unless-stopped

  web:
    build: ./web
    image: ${DOCKERHUB_USER}/threetier-web:1.0
    ports:
      - "8080:80"
    depends_on:
      app:
        condition: service_healthy
    networks: [frontend]
    restart: unless-stopped

volumes:
  db_data:

networks:
  frontend:
  backend:
```

And `.env` beside it:

```bash
cat > .env <<'EOF'
DB_NAME=appdb
DB_USER=appuser
DB_PASSWORD=change-me-in-real-life
APP_ENV=compose
DOCKERHUB_USER=your-dockerhub-username
EOF
```

Validate before you run — this resolves every variable and shows you the real config:

```bash
docker compose config
```

## 3.2 One command (5 min)

```bash
docker compose up -d --build
```

Watch the ordering in the output: db created → **waits for db to be healthy** → app created → waits for app healthy → web created. That's `depends_on` + `healthcheck` doing their job.

```bash
docker compose ps                       # STATUS column shows (healthy)
docker compose logs -f app              # Ctrl-C to stop following
docker compose logs db | tail -3
curl -s localhost:8080/ | python -m json.tool
```

Note the visit count started fresh: this is a *new* named volume, `threetier_db_data`, not the `pgdata` you made by hand.

```bash
docker volume ls | grep threetier
docker network ls | grep threetier
```

## 3.3 Prove the healthcheck is doing something (6 min)

Comment out the `condition: service_healthy` under `app.depends_on` (leave `depends_on: [db]`), then:

```bash
docker compose down
docker compose up -d
docker compose logs app | head -20
```

You'll see the app's retry loop firing — `schema init deferred, DB not reachable yet`. Without the retry logic in `app.py` this would be a crash loop. Put the condition back:

```bash
docker compose down && docker compose up -d
docker compose ps
```

**The lesson:** healthcheck + condition fixes start-up ordering; app-level retries fix everything else. You want both. Belt and braces is the correct engineering answer here, not paranoia.

## 3.4 Day-to-day operations (7 min)

```bash
docker compose exec app sh -c 'env | grep DB_'
docker compose exec db psql -U appuser -d appdb -c "SELECT count(*) FROM visits;"

docker compose restart app              # rolling a single service
docker compose stop web && docker compose start web

# scale the app tier — nginx round-robins via Docker DNS
docker compose up -d --scale app=3
docker compose ps
for i in 1 2 3 4 5 6; do curl -s localhost:8080/ | python -c "import sys,json; print(json.load(sys.stdin)['served_by'])"; done
```

Different `served_by` hostnames = load balancing across replicas.

> Caveat worth knowing: `container_name:` and host `ports:` can't be used on a scaled service — that's why the `app` service has neither. nginx's DNS-based balancing here is round-robin with caching, not a real load balancer; production means an upstream with health checks, or a service mesh, or Kubernetes.

Scale back: `docker compose up -d --scale app=1`

## 3.5 Teardown, and the dangerous flag (4 min)

```bash
docker compose down          # containers + networks gone; VOLUMES KEPT
docker volume ls | grep threetier
docker compose up -d         # visit count resumes where it left off

docker compose down -v       # -v ALSO DELETES NAMED VOLUMES. Data is gone.
docker volume ls | grep threetier
```

Burn that distinction in now, in a lab, not later in staging.

### ✅ CHECKPOINT 3
```bash
docker compose config >/dev/null && echo "valid"
docker compose up -d && sleep 25 && docker compose ps
curl -s localhost:8080/ | python -m json.tool
```
All three services show `(healthy)`. You can explain why `depends_on` alone is insufficient.

Leave it running or `docker compose down` — Module 4 runs everything inside a VM.

---
---

# MODULE 4 — IaC with Vagrant (35 min)
**Goal:** a VM defined in code that installs Docker on itself, then runs our stack. Destroy it and rebuild from nothing.

## 4.1 The Vagrantfile (7 min)

```bash
mkdir -p vagrant && cd vagrant
```

Create `Vagrantfile`:

```ruby
Vagrant.configure("2") do |config|
  config.vm.box = "ubuntu/jammy64"
  config.vm.box_check_update = false
  config.vm.hostname = "docker-host"

  config.vm.network "private_network", ip: "192.168.56.20"
  config.vm.network "forwarded_port", guest: 8080, host: 8080, auto_correct: true

  config.vm.synced_folder "..", "/vagrant"

  config.vm.provider "virtualbox" do |vb|
    vb.name   = "day6-docker-host"
    vb.memory = 2048
    vb.cpus   = 2
  end

  config.vm.provision "shell", path: "provision.sh"
end
```

Four separate concerns, all in one reviewable file: **what machine** (box, memory, cpus), **how to reach it** (private network, port forward), **where the code lives** (synced folder), **what to install** (provisioner).

## 4.2 The provisioner — and why idempotency matters (5 min)

Copy `solutions/vagrant/provision.sh` next to your Vagrantfile, then read it before running it:

```bash
cp ../../solutions/vagrant/provision.sh .    # adjust path to wherever the kit is
cat provision.sh
```

Every mutating step is guarded:

- `if ! command -v docker` — don't reinstall an existing Docker
- `if ! id -nG vagrant | grep -qw docker` — don't re-add the group
- `set -euo pipefail` — fail loudly and early rather than half-provisioning

Why it matters: provisioners run **once** on first `vagrant up`. Any later `vagrant provision` re-runs the whole script from the top. A non-idempotent script means "re-provision" becomes "break the box."

## 4.3 Up (8 min — box download is the slow part)

```bash
vagrant up
```

Narrate what scrolls past: box download (cached after the first time) → VM import → boot → SSH ready → synced folder mount → provisioner output.

```bash
vagrant status
vagrant ssh
```

Inside the VM:

```bash
hostname
ip addr show | grep 192.168
docker --version
docker compose version
docker run --rm hello-world
ls /vagrant                # your project, from the host
```

## 4.4 Run the whole stack inside the VM (6 min)

Still inside the VM:

```bash
cd /vagrant/solutions      # or wherever your compose file landed
docker compose up -d --build
docker compose ps
curl -s localhost:8080/
exit                        # back to your host
```

Now from your **host** browser or terminal:

```bash
curl -s localhost:8080/ | python -m json.tool
```

Stop and appreciate the full stack you just assembled: host → port-forward → **VM** → Docker → **three containers** → named volume. Vagrant made the machine, the provisioner installed the runtime, Docker packaged the app, Compose ran the set.

## 4.5 Idempotency and disposability (6 min)

```bash
vagrant provision            # re-runs the script: "already present, skipping"
vagrant reload --provision   # reboot + re-provision
vagrant halt                 # power off, disk kept
vagrant up                   # back in ~20s, no re-provision
```

Then the whole point of IaC:

```bash
vagrant destroy -f
vagrant status
vagrant up                   # rebuilt from the file alone. Nothing was lost that mattered.
```

Nothing about that VM existed outside the Vagrantfile and the provisioner. **Cattle, not pets.**

## 4.6 Guided demo: multi-machine (3 min — watch, don't type)

`solutions/vagrant/multi-machine/Vagrantfile` defines two VMs from one file:

- `dbvm` (192.168.56.31) — Postgres in a container, port 5432 published on the VM
- `appvm` (192.168.56.32) — app + web containers, `DB_HOST` pointing at `dbvm`'s **LAN IP**

```bash
cd ../../solutions/vagrant/multi-machine
vagrant status
vagrant up                 # both — or `vagrant up dbvm` for one
vagrant ssh appvm
vagrant destroy -f
```

Two things to take from it:

1. `config.vm.define` blocks share the common config above them, so provisioning stays DRY.
2. The DB is no longer reachable by the name `db` — Docker DNS doesn't cross machines. Cross-host service discovery is exactly the gap that overlay networks, Consul and Kubernetes exist to fill. That's the bridge to the next topic.

### ✅ CHECKPOINT 4
```bash
vagrant destroy -f && vagrant up && vagrant ssh -c "docker --version"
```
One command, from nothing, to a Docker host. You can explain why the provisioner must be idempotent.

---
---

# Homework

| # | Task | Done when |
|---|---|---|
| 1 | **Multi-stage build.** Rewrite `app/Dockerfile` with a builder stage that compiles wheels and a slim runtime stage that copies them. Report before/after `docker images` size. | Image is measurably smaller and still passes its healthcheck. |
| 2 | **Static assets in the web tier.** Add an `index.html` served by nginx at `/static/`, proxying only `/api/` to the app. Rebuild `threetier-web:1.1`. | `curl localhost:8080/static/` returns your page; `/api/` still hits Flask. |
| 3 | **Harden the compose file.** Add resource limits (`deploy.resources.limits`), an `app` bind mount for dev hot-reload, and move secrets to `env_file` with `.env` git-ignored. | `docker compose config` is valid and `.env` is not in `git status`. |
| 4 | **Break it, then read it.** Deliberately trigger three of the nine "things that will bite you", capture the exact error text for each, and write the one-line fix. | A short doc with 3 × (symptom → cause → fix). |
| 5 | **Push `:1.1` and pull it elsewhere.** Tag with a git SHA as well as `1.1`. Run the stack on a fresh machine (or the Vagrant VM) using only `image:` — no `build:`. | Stack comes up from registry images alone. |
| 6 | **Take-home: multi-machine Vagrant.** Extend the two-VM setup to three: `dbvm`, `appvm`, `webvm`, with nginx on `webvm` proxying to `appvm`. Document what broke and how you found it. | `vagrant up` from clean produces a working page on the forwarded port. |
| 7 | **Write the README.** Architecture diagram, prerequisites, `up`/`down` commands, environment variable table, and a troubleshooting section. Assume the reader is you in six months. | Someone else follows it start to finish without asking you anything. |

---

# Rescue commands

| Symptom | Command |
|---|---|
| Port already in use | `docker ps -a` · `lsof -i :8080` · change the host side of `-p` |
| Something's wrong, no idea what | `docker compose logs --tail=50` |
| Container keeps restarting | `docker inspect <name> --format '{{.State.ExitCode}} {{.State.Error}}'` |
| Healthcheck failing | `docker inspect <name> --format '{{json .State.Health}}' \| python -m json.tool` |
| Name resolution failing | `docker exec <name> getent hosts <other>` · check both are on the same network |
| Disk full | `docker system df` then `docker system prune -a --volumes` (**reads that flag carefully**) |
| Total reset for this project | `docker compose down -v && docker system prune -f` |
| Vagrant SSH hangs | `vagrant halt -f && vagrant up` · check VirtualBox GUI for a boot prompt |
| Vagrant network conflict | VirtualBox only allows `192.168.56.0/21` host-only ranges by default |
