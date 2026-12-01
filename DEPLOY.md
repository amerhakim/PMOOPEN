# Deploying DivePM

This repository is OpenProject 17.7 with the PMO modules added on top. The whole stack builds from this repository and
runs with Docker Compose on any Linux server or cloud VM.

## What is added to OpenProject

| Module | What it gives |
|---|---|
| `modules/payment_terms` | Contract lines and payment schedules per project, Project Invoices report, Invoice Analysis dashboard, PMO Dashboard cards, Excel import and export |
| `modules/vendor_management` | Vendors, purchase orders (PDF export, line items, approvals), vendor invoices, delivery notes, AI purchase-order and invoice readers |
| `modules/ms_project_import` | Imports MS Project files into work packages; importing the same file name again applies only what changed. Also keeps the work package status in step with % complete |
| `modules/raid_log` | Risks, issues, actions and decisions with an AI assistant |
| `modules/custom_branding` | The DivePM sign-in page, logo and colours. Administration > Custom Branding changes the header logo and the colours; the sign-in pictures are in `modules/custom_branding/login_assets` |
| `modules/impersonation` | Administrators can act as another user |

## Requirements

* A Linux server with Docker 24+ and the Compose plugin (`docker compose version`).
* 4 CPU cores and 8 GB RAM for the build, 4 GB RAM to run; 20 GB free disk.
* The first build takes about 10 minutes (it compiles the front end).
* Optional: an [Ollama](https://ollama.com) server for the AI readers. Everything else works without it.

## First start

```bash
git clone <this repository> pmo-openproject
cd pmo-openproject/deploy
cp .env.example .env
```

Edit `.env`:

* `OPENPROJECT_HOST__NAME`: the address people use in the browser (without `http://`), for example `pmo.example.com`.
* `OPENPROJECT_HTTPS`: `true` when the site is served over HTTPS.
* `SECRET_KEY_BASE`, `POSTGRES_PASSWORD`, `COLLABORATIVE_SERVER_SECRET`: set your own random values
  (`openssl rand -hex 32`). The stack refuses to start while they are empty.
* `PORT`: `127.0.0.1:8080` keeps the app private behind your own HTTPS proxy; `0.0.0.0:8080` opens it to the network.
* `COLLABORATIVE_SERVER_URL`: `ws://<host>/hocuspocus` (`wss://` with HTTPS).

Then build and start:

```bash
docker compose up -d --build
docker compose logs -f seeder     # first start: creates the database, applies every migration
```

When `docker compose ps` shows `web` as healthy, open the address and sign in with **admin / admin**. You are asked to
change the password at the first sign in.

The seeder runs on every start: it creates the database the first time and applies new migrations on every update.

## After the first sign in

1. Administration > Emails: set up SMTP, otherwise no e-mail notifications leave the system (in-app notifications work
   without it).
2. Administration > Users and permissions: the PMO roles (PMO Director, Portfolio Manager, Program Manager, Project
   Manager, Procurement Manager, Finance, ...) already exist with their permissions. Give people their roles.
3. Enable the modules per project (Project settings > Modules): Payment Terms, Vendor management, MS Project import,
   RAID log. New projects get them by default.
4. Optional AI readers: run Ollama on the same host (or any reachable host) and set `RAID_LOG_OLLAMA_HOST` in `.env`
   (default `http://host.docker.internal:11434`). `RAID_LOG_OLLAMA_MODEL` and `VENDOR_MANAGEMENT_OLLAMA_MODEL` choose
   the models; add them under `environment:` in `docker-compose.yml` when you need to change the defaults.

## Updating

```bash
git pull
docker compose up -d --build
```

Migrations run by themselves. Take a backup first (below).

## Backup and restore

```bash
# database
docker compose exec -T db pg_dump -U postgres -Fc openproject > backup-$(date +%F).dump
# uploaded files (attachments)
docker run --rm -v deploy_opdata:/data -v "$PWD":/out alpine tar czf /out/opdata-$(date +%F).tgz -C /data .
```

Restore into a fresh stack (before the first `up`, or after `docker compose down`):

```bash
docker compose up -d db
docker compose exec -T db dropdb -U postgres --if-exists openproject
docker compose exec -T db createdb -U postgres openproject
docker compose exec -T db pg_restore -U postgres -d openproject --no-owner < backup.dump
docker compose up -d --build
```

The volume name starts with the folder name of the compose project (`deploy_` when you run it from `deploy/`).

## Moving the data of an existing server

Take the dump and the `opdata` archive on the old server as above, restore them on the new one, and start the stack. The
seeder applies any migration the dump does not have yet.

## Troubleshooting

* `docker compose logs web worker seeder`: the application and background-job logs.
* `docker compose ps`: every service should be `running`; `web` `healthy`.
* The browser shows a host error: `OPENPROJECT_HOST__NAME` must match the address in the browser exactly.
* Real-time co-editing does not connect: check `COLLABORATIVE_SERVER_URL` and that your proxy forwards `/hocuspocus`
  (the bundled Caddy proxy in `deploy/proxy` already does).
* Importing MS Project files needs Java, which is part of the image; nothing to install.
