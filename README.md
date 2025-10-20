# memoryware-ng — Shopware 6 on FrankenPHP (Production-Ready, Worker-Mode)

> High-performance, scalable, containerized Shopware 6 runtime powered by FrankenPHP workers, Caddy, Redis-compatible caching, and production-grade ergonomics.

## Status & Branch Strategy

- **main**: Active development (nightly). May be broken at any time. All PRs must target `main`.
- **stable**: Project “bleeding edge” line for both memoryware-ng and Shopware. Tracks the newest viable combo. Fast-moving; not LTS.
- **releases**: Versioned tags cut from `stable` after smoke tests. Use once available if you need stability.

Suggested workflow:
- Create short-lived branches from `main` (e.g., `feature/frankenphp-autoscale`, `perf/redis-zstd-cache`, `fix/healthcheck-flake`).
- Open focused PRs against `main` with a concise description and test plan.
- Maintainers periodically forward-merge to `stable`; releases are tagged from there.

## Why memoryware-ng?

Traditional PHP-FPM + nginx stacks pay a cold-boot tax on every request. FrankenPHP runs PHP in a modern server with a persistent worker model, keeping the Symfony kernel warm between requests and dramatically reducing latency while increasing throughput. This project aims to package those wins into a predictable, immutable, production-ready runtime for Shopware 6.

## Potential Performance Gains (Targets)

Relative to a tuned PHP-FPM 8.3 on Alpine + nginx baseline (same hardware):
- p50 latency: ~30–60% lower
- p95 latency: ~20–40% lower
- Throughput (RPS): ~50–100% higher
- CPU per request: ~20–40% lower
- Cold-starts: ~50–90% fewer

Notes:
- These are directional goals, not guarantees. Results depend on plugins, theme, data volume, I/O, and traffic shape.
- Worker-mode benefits compound with Redis-backed caches and prewarmed kernels.

## Architecture at a Glance

- FrankenPHP + Caddy in worker mode (persistent Symfony kernel)
- MariaDB as primary datastore
- Valkey/Redis for caches, sessions, locks, and cart persistence
- RabbitMQ for async workloads via Symfony Messenger (async, failed, low_priority)
- Optional OpenSearch for product search and indexing
- Immutable build: Shopware installed at image build-time, not container boot
- Boot automation: install/update DB, assets, theme compile, cache warmup
- Container roles: `app` (web), `worker` (queue consumer), `tasker` (scheduled tasks)

## Roadmap (reflects early/empty repo state)

- [x] Public repository scaffolded
- [x] High-level design goals captured
- [ ] Multi-stage Dockerfile (base → builder → installer → runtime)
- [ ] Build-time Shopware installation (version pinned via `SHOPWARE_VERSION`)
- [ ] Entry-point orchestration (privilege drop, dir/perm setup, health)
- [ ] Environment validation and safe defaults
- [ ] Deployment automation (install/update, hooks, theme compile, cache warmup)
- [ ] Symfony configs: Redis caches, sessions, rate limiter, locks, Messenger
- [ ] Caddy + FrankenPHP worker configuration (HTTP/2, HTTP/3-ready)
- [ ] Health checks: `/health` (web) and `/api/_info/health-check` (app)
- [ ] Container modes: `app`, `worker`, `tasker` with graceful shutdown
- [ ] Docker Compose profiles (dev/prod) with health-gated dependencies
- [ ] Swarm/K8s overlay and horizontal scaling notes
- [ ] Observability: OpenTelemetry wiring
- [ ] Security hardening: headers, path blocking, rate limits
- [ ] Performance playbook: zstd, HTTP cache, object cache, number ranges
- [ ] Example CI (build → test → publish → deploy)
- [ ] Release automation (tags from `stable`)

As items land, they’ll be checked off. Early adopters should follow `main` and expect rapid change.

## What This Aims to Deliver (Teaser)

- Warm-kernel request path with significantly lower TTFB vs FPM
- Zero-runtime composer install: faster boots and fewer surprises
- Redis-backed caches/sessions/locks designed for multi-replica safety
- Predictable deployments via immutable images and health-gated rollouts
- Optional S3-backed media and static theme assets for cluster mode

## Getting Started (Early Preview)

This section will grow as the build stabilizes.

- Build image (version pinned):
```bash
docker compose build
```
- Start stack (health-gated):
```bash
docker compose up -d
```
- Follow logs:
```bash
docker compose logs -f
```

## Contribution Guide

### Conventional Commits

Use Conventional Commits for clear intent and automated changelogs:
- `feat(scope): summary` — new feature
- `fix(scope): summary` — bug fix
- `perf(scope): summary` — performance improvement
- `refactor(scope): summary` — internal, no behavior change
- `docs(scope): summary` — docs only
- `chore(scope): summary` — tooling/infra
- `test(scope): summary` — tests only

Examples:
- `feat(worker): add autoscaling hints for FRANKENPHP_NUM_WORKERS`
- `perf(cache): enable zstd compression for HTTP cache`

### Branching & PRs

- Branch from `main`: `feature/<slug>`, `fix/<slug>`, `perf/<slug>`
- Keep PRs focused; include a test plan and any perf notes
- All PRs must target `main`
- Maintainers merge forward to `stable`; releases are tagged from `stable`

### Code & Project Conventions

- Favor immutable builds: no composer installs at runtime
- Keep container filesystem overlays under `rootfs/` mirroring container paths
- Use Redis-compatible backends for caches/sessions/locks
- Disable auto-updaters in production paths; explicit, reviewed changes only

### Issues & Discussions

- For features, describe expected impact (perf, ops) and minimal viable scope
- For bugs, include logs, environment, reproduction steps

## Comparing to a Typical FPM/nginx Stack (Aspirational)

- **Lower latency**: Persistent workers reduce bootstrap overhead
- **Better CPU efficiency**: Fewer cycles per request yields more headroom
- **Simpler runtime**: Single web+PHP server (FrankenPHP) with first-class worker support
- **Horizontal scaling**: Redis-backed sessions/locks/caches designed for multi-replica safety
- **Faster rollouts**: Immutable images with preinstalled Shopware reduce cold-path risk

## License

Will be added alongside the first pre-release tag. Until then, treat the repository as a public preview without warranty.

## Acknowledgments

Built on modern PHP tooling (FrankenPHP, Caddy) and the Symfony/Shopware ecosystem.
