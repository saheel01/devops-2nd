# Session kit — Containers, Compose & IaC

    starter/        what you build FROM (app code + nginx.conf, no Dockerfiles)
      app/          app.py, requirements.txt, .dockerignore
      web/          nginx.conf
    solutions/      finished, annotated versions of everything
      app/Dockerfile
      web/Dockerfile
      docker-compose.yml, .env, .env.example
      vagrant/Vagrantfile, provision.sh
      vagrant/multi-machine/Vagrantfile
    LAB-GUIDE.md    the four modules, step by step

## Quick start
    cp -r starter threetier && cd threetier      # then follow LAB-GUIDE.md

## Or just see it working
    cd solutions
    cp .env.example .env      # edit DOCKERHUB_USER
    docker compose up -d --build
    curl localhost:8080/
