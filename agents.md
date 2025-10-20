# Shopware 6 Production Docker Architecture - Agent Documentation

## Project Overview

This project is a **production-ready Docker containerization system** for **Shopware 6**, an enterprise e-commerce platform built on PHP and Symfony framework. The primary goal is to provide a **high-performance, scalable, and maintainable deployment solution** that works equally well for single-server setups and multi-server cluster deployments.

The architecture uses **FrankenPHP** (a modern PHP application server built on Caddy) running in **worker mode**, which keeps the PHP application in memory between requests, dramatically improving performance compared to traditional PHP-FPM or mod_php approaches.

## Project Directory Structure

**CRITICAL**: The directory structure below MUST be maintained exactly as specified. The `rootfs/` directory structure mirrors the container filesystem and is copied into the Docker image during build. Do not modify these paths.

```
/
├── Dockerfile                          # Multi-stage Docker build definition
├── docker-compose.yml                  # Standard deployment orchestration
├── docker-compose.swarm.yml            # Docker Swarm overlay configuration
├── env.example                         # Environment variable template
├── README.md                           # User-facing documentation
├── agents.md                           # This file - agent documentation
└── rootfs/                            # Container filesystem overlay (CRITICAL STRUCTURE)
    ├── etc/
    │   └── caddy/
    │       └── Caddyfile               # Caddy web server configuration
    ├── usr/
    │   └── local/
    │       └── bin/
    │           └── docker-entrypoint.sh # Container initialization script
    └── var/
        └── www/
            └── html/
                ├── .shopware-project.yml # Deployment helper configuration
                └── config/
                    └── packages/         # Symfony package configurations
                        ├── cache.yaml           # Redis cache configuration
                        ├── framework.yaml       # Symfony framework config (sessions, messenger)
                        ├── rate_limiter.yaml    # Rate limiting configuration
                        └── shopware.yaml        # Shopware-specific configuration
```

### The rootfs/ Directory Explained

The `rootfs/` directory is a **filesystem overlay** that mirrors the structure inside the Docker container. During the Docker build process (in the runtime stage), the contents of `rootfs/` are copied directly into the container:

```dockerfile
COPY rootfs/ /
```

This means:
- `rootfs/etc/caddy/Caddyfile` → `/etc/caddy/Caddyfile` in container
- `rootfs/usr/local/bin/docker-entrypoint.sh` → `/usr/local/bin/docker-entrypoint.sh` in container
- `rootfs/var/www/html/config/packages/cache.yaml` → `/var/www/html/config/packages/cache.yaml` in container

**Why this structure cannot be broken:**
1. The Dockerfile explicitly copies `rootfs/` to root (`/`) in the container
2. The entrypoint script is hardcoded to `/usr/local/bin/docker-entrypoint.sh`
3. Caddy expects its configuration at `/etc/caddy/Caddyfile`
4. Shopware expects configuration files in `/var/www/html/config/packages/`
5. Deployment helper looks for `.shopware-project.yml` in `/var/www/html/`

**When adding new configuration files**, maintain this structure:
- Web server configs → `rootfs/etc/caddy/`
- Scripts → `rootfs/usr/local/bin/`
- Shopware/Symfony configs → `rootfs/var/www/html/config/packages/`
- Deployment hooks → `rootfs/var/www/html/.shopware-project.yml`

## Core Philosophy and Goals

### Build-Time Immutability
The project implements a **build-time installation strategy** where Shopware is completely installed during Docker image building, not at runtime. This means:
- The Shopware version is **locked** at build time using the SHOPWARE_VERSION argument in the Dockerfile
- All dependencies (PHP packages via Composer) are pre-installed in the image
- No runtime composer installs or updates occur
- To upgrade Shopware, you rebuild the image with a new version tag
- This ensures **predictable deployments** and **zero-downtime updates** via blue-green deployment strategies

### Runtime Configuration
At container startup (runtime), the system:
- Uses **deployment-helper** (Shopware's official deployment tool) to handle database migrations, plugin installations, and maintenance tasks
- Applies conditional boot operations (theme compilation, cache warming, DAL indexing) based on environment variables
- Validates system health before accepting traffic
- Configures itself for either single-server or cluster mode based on S3 configuration presence

## Technical Stack and Documentation Sources

### Core Technologies

1. **Shopware 6** (v6.6.10.6 default)
   - PHP 8.3-based e-commerce platform
   - Built on Symfony 6 framework
   - Documentation: https://developer.shopware.com/

2. **FrankenPHP with Worker Mode**
   - Modern PHP application server using Caddy as the web server
   - Worker mode keeps PHP application in memory (persistent worker processes)
   - Based on official Shopware image: `shopware/docker-base:8.3-frankenphp-otel`
   - Includes OpenTelemetry instrumentation for observability
   - Documentation: https://frankenphp.dev/

3. **MariaDB 10.11**
   - Primary relational database for Shopware data
   - Optimized with InnoDB buffer pool (1GB), query cache settings
   - Documentation: https://mariadb.org/documentation/

4. **Valkey 7.2**
   - Redis drop-in replacement (open-source fork)
   - Used for multiple purposes across different databases:
     - Database 0: Symfony cache pools (app, system, http, object, state)
     - Database 1: User sessions
     - Database 2: Shopware persistent connection (cart storage with Zstd compression, number ranges)
     - Database 3: Distributed locks (flock replacement for worker mode compatibility)
   - Documentation: https://valkey.io/

5. **RabbitMQ 3.12**
   - AMQP message broker for asynchronous task processing
   - Handles queues: async, failed, low_priority
   - Used by Symfony Messenger component
   - Documentation: https://www.rabbitmq.com/documentation.html

6. **OpenSearch 2.11**
   - Elasticsearch-compatible search engine
   - Provides product search and indexing capabilities
   - Note: Disabled in some configurations, but available
   - Documentation: https://opensearch.org/docs/

7. **Symfony Framework Components**
   - Session Management: Redis-based sessions for horizontal scaling
   - Cache Pools: Redis adapters for all cache types
   - Messenger: AMQP transport for async processing
   - Rate Limiting: Protects login and API endpoints
   - Lock Component: Redis-based distributed locks
   - Documentation: https://symfony.com/doc/current/index.html

8. **Caddy Web Server**
   - Configured via Caddyfile in `/etc/caddy/Caddyfile`
   - Handles HTTP/HTTPS serving, security headers, static file serving
   - Integrated with FrankenPHP for PHP execution
   - Documentation: https://caddyserver.com/docs/

## Deployment Modes and Container Architecture

### Container Modes

The system supports three container modes, controlled by the `CONTAINER_MODE` environment variable:

1. **App Mode** (`CONTAINER_MODE=app`, default)
   - Runs FrankenPHP web server
   - Serves HTTP requests
   - Can optionally run background worker and tasker processes (if `ENABLE_BACKGROUND_WORKER` and `ENABLE_BACKGROUND_TASKER` are enabled)
   - Exposes ports 80 and 443
   - Executes deployment-helper on startup

2. **Worker Mode** (`CONTAINER_MODE=worker`)
   - Dedicated message queue consumer
   - Processes async jobs from RabbitMQ (emails, indexing, imports)
   - Runs `messenger:consume async failed low_priority` continuously
   - Memory limit and time limit configurable via environment variables
   - Automatically restarts on errors
   - Skips deployment-helper execution (`SKIP_DEPLOYMENT=true`)

3. **Tasker Mode** (`CONTAINER_MODE=tasker`)
   - Dedicated scheduled task runner
   - Executes periodic maintenance tasks (cleanup, scheduled operations)
   - Runs `scheduled-task:register` and `scheduled-task:run` continuously
   - Configurable execution intervals
   - Skips deployment-helper execution (`SKIP_DEPLOYMENT=true`)

### Deployment Profiles

The docker-compose.yml supports two profiles:

1. **Development Profile** (default)
   - Service name: `shopware-dev`
   - Uses Docker volumes for code storage
   - Supports optional bind mounts for live code editing
   - Includes Composer and NPM for debugging
   - Services: shopware-dev, shopware-worker-dev, shopware-tasker-dev

2. **Production Profile**
   - Service name: `shopware-prod`
   - Uses Docker volumes exclusively
   - Code is immutable (baked into image)
   - Better performance and isolation
   - Services: shopware-prod, shopware-worker-prod, shopware-tasker-prod

### Single-Server vs Cluster Mode

**Single-Server Mode:**
- Filesystem: Local disk storage
- Media files stored in Docker volumes
- Theme compilation: Dynamic mode (compiled on-demand)
- Suitable for: Small to medium deployments, development, staging

**Cluster Mode** (auto-detected when S3 is configured):
- Filesystem: S3-compatible object storage (AWS S3, MinIO, DigitalOcean Spaces, Backblaze B2, etc.)
- Media files stored in S3 buckets (public and private)
- Theme compilation: Static mode (pre-compiled and served from S3)
- Distributed locks via Redis (required for multi-instance safety)
- Suitable for: Multi-server deployments, Docker Swarm, Kubernetes
- Enables horizontal scaling: Add/remove app containers dynamically
- Zero-downtime deployments via rolling updates

## Docker Build Process

**File Path**: `Dockerfile` (in project root)

The Dockerfile MUST be in the project root directory. It uses a **multi-stage build** with distinct purposes:

### ⚠️ CRITICAL: Environment Variable Inheritance

**IMPORTANT NOTICE FOR RECREATION**: Before implementing environment variable constraints or validation, you MUST first inspect all environment variables already defined in the base Docker image (`shopware/docker-base:8.3-frankenphp-otel`). 

**Why this matters:**
- The base image may already set environment variables (PHP configs, FrankenPHP settings, paths, etc.)
- Your custom environment variables might conflict with or override base image defaults
- Validation logic might inadvertently block required base image variables
- Some PHP/Caddy behaviors depend on specific env vars being present

**Recommended approach:**
1. **First**: Run `docker run --rm shopware/docker-base:8.3-frankenphp-otel env` to list all inherited variables
2. **Second**: Document which variables the base image provides
3. **Third**: Design your environment variable strategy to complement (not conflict with) base image variables
4. **Fourth**: Only then implement validation and constraints in the entrypoint script

This prevents environment variable conflicts that can cause cryptic failures during container startup.

### Stage 1: Base
- Starts from `shopware/docker-base:8.3-frankenphp-otel`
- Installs system packages: git, unzip, curl, wget, supervisor, gosu
- Verifies required PHP extensions (amqp, apcu, bcmath, curl, dom, fileinfo, gd, gmp, iconv, intl, json, libxml, mbstring, openssl, pcre, pdo, pdo_mysql, phar, simplexml, soap, xml, zip, zlib, zstd, redis)
- These extensions are provided by the base image but verified to catch any upstream changes

### Stage 2: Builder
- Installs Node.js 22.x from NodeSource repository (needed for frontend asset compilation)
- Installs Composer 2.x (PHP dependency manager)
- Provides development tools for the build process

### Stage 3: Installer
- **Critical stage**: This is where Shopware gets installed into the image
- Uses `composer create-project shopware/production:${SHOPWARE_VERSION}` to install Shopware at a specific version
- Installs additional packages:
  - `shopware/deployment-helper`: Automated deployment management
  - `shopware/docker`: Docker-specific Shopware configurations
  - `league/flysystem-aws-s3-v3`: S3 filesystem adapter for cluster mode
  - `symfony/amqp-messenger`: RabbitMQ integration for Symfony Messenger
- Frontend assets are pre-built in production packages (no manual build needed)
- All installed to `/tmp/shopware` directory

### Stage 4: Runtime
- Final production image
- Installs Node.js 22.x again (needed at runtime for theme compilation)
- Copies Composer (needed at runtime for potential plugin installations)
- Creates necessary directories with proper permissions
- Copies pre-installed Shopware from installer stage to `/var/www/html`
- Copies configuration files from `rootfs/` directory (overlays custom configs)
- Sets ownership to `www-data:www-data` (PHP-FPM user)
- Makes entrypoint script executable
- Configures environment variables for FrankenPHP
- Sets up health check endpoint: `/api/_info/health-check`
- Exposes ports 80 and 443
- Sets entrypoint to `/usr/local/bin/docker-entrypoint.sh`
- Default command: `frankenphp run --config /etc/caddy/Caddyfile`

**Key Insight**: The Shopware version is baked into the image at build time. To upgrade, you change `SHOPWARE_VERSION` in .env, rebuild the image, and deploy the new image. This ensures immutable infrastructure and predictable deployments.

## Entrypoint Script Logic

**File Path**: `rootfs/usr/local/bin/docker-entrypoint.sh`

The entrypoint script MUST be located at `rootfs/usr/local/bin/docker-entrypoint.sh` to be copied to `/usr/local/bin/docker-entrypoint.sh` in the container. This path is hardcoded in the Dockerfile's ENTRYPOINT directive.

The script orchestrates container initialization through the following stages:

### 1. Privilege Switching
- Initially runs as root (required for setting permissions)
- Uses `gosu` to switch to `www-data` user for security
- Re-executes itself as www-data

### 2. Environment Validation
- Validates required environment variables (REDIS_HOST, REDIS_PORT, RABBITMQ credentials, AMQP settings)
- Exits with clear error messages if required variables are missing
- Auto-configures LOCK_DSN if not provided (defaults to redis://REDIS_HOST:REDIS_PORT/3)
- **Important**: This validation only checks for custom application variables, not base image variables (see "Environment Variable Inheritance" section in Docker Build Process)

### 3. Deployment Mode Detection
- Checks if S3 configuration is complete (all S3_* variables present)
- Logs whether running in CLUSTER MODE or SINGLE-SERVER MODE
- Displays filesystem configuration and theme compilation mode

### 4. System Information Display
- Shows PHP version, Composer version, Node.js version, NPM version
- Displays APP_ENV, CONTAINER_MODE, FRANKENPHP_CONFIG

### 5. Service Health Waiting
- Relies on docker-compose health checks (depends_on with condition: service_healthy)
- No manual waiting logic needed

### 6. Permission Setup
- Adds `varnish` hostname to `/etc/hosts` (prevents DNS errors)
- Creates necessary directories (var/cache, var/log, public/media, public/thumbnail, public/sitemap, public/theme, files, config/jwt)
- Sets ownership and permissions (775) for writable directories

### 7. Cache Clearing
- Removes Symfony cache (`rm -rf /var/www/html/var/cache/*`)
- Ensures environment variable changes are picked up

### 8. Installation Verification
- Checks that Shopware is pre-installed (looks for `public/index.php` and `bin/console`)
- Checks that deployment-helper is available (`vendor/bin/shopware-deployment-helper`)
- Exits with error if either is missing (indicates corrupted image)

### 9. Deployment Helper Execution
- Skips if `SKIP_DEPLOYMENT=true`
- Runs `vendor/bin/shopware-deployment-helper run --no-interaction`
- Deployment-helper handles:
  - Database installation (first run): `system:install`
  - Database migrations (subsequent runs): `system:update`
  - Plugin installation (missing plugins only, no auto-updates)
  - Execution of hooks defined in `.shopware-project.yml`
  - Asset installation, theme compilation (based on hooks)
- Exits on failure

### 10. System Pre-Rollout Check
- Skips for worker/tasker containers
- Runs if `RUN_SYSTEM_CHECK=true`
- Executes `php bin/console system:check -c pre_rollout`
- Verifies system is healthy before accepting traffic
- Exits container on failure (prevents unhealthy instances from serving traffic)

### 11. Container Mode Execution
- **Worker Mode**: Runs `start_worker()` function (messenger:consume loop)
- **Tasker Mode**: Runs `start_tasker()` function (scheduled-task loop)
- **App Mode**: 
  - Optionally starts background worker process (if `ENABLE_BACKGROUND_WORKER=true`)
  - Optionally starts background tasker process (if `ENABLE_BACKGROUND_TASKER=true`)
  - Executes FrankenPHP: `gosu www-data frankenphp run --config /etc/caddy/Caddyfile`

### 12. Graceful Shutdown
- Trap SIGTERM and SIGINT signals
- Runs cart migration (`cart:migrate`) for app containers
- Kills background processes gracefully
- Waits for processes to exit
- Ensures clean shutdown

## Configuration Files and Their Purposes

### Environment Configuration

**File Paths**: 
- Template: `env.example` (in project root)
- Active config: `.env` (in project root, created by user, gitignored)

The `env.example` file is the master template for all runtime configuration. Users copy this to `.env` and customize values. The `.env` file MUST be in the project root (same directory as `docker-compose.yml`) to be automatically loaded by Docker Compose.

**⚠️ Important Note**: These are **application-level** environment variables. The base Docker image (`shopware/docker-base:8.3-frankenphp-otel`) may already define additional environment variables. When recreating this project, always inspect the base image's environment variables first to avoid conflicts (see "Environment Variable Inheritance" section in Docker Build Process).

It contains:

**Build-Time Configuration:**
- `SHOPWARE_VERSION`: Locked version for image build (e.g., v6.6.10.6)

**Application Settings:**
- `APP_ENV`: Environment mode (prod, dev)
- `APP_SECRET`: Symfony secret key for encryption
- `APP_URL`: Public URL of the shop

**Database Configuration:**
- `DB_NAME`, `DB_USER`, `DB_PASSWORD`, `DB_ROOT_PASSWORD`: MariaDB credentials
- `DB_PORT`, `DB_HOST`: Connection details

**Redis Configuration:**
- `REDIS_HOST`, `REDIS_PORT`: Valkey connection
- `REDIS_URL`: Auto-constructed connection string
- `LOCK_DSN`: Distributed lock DSN (Redis database 3)

**RabbitMQ Configuration:**
- `RABBITMQ_DEFAULT_USER`, `RABBITMQ_DEFAULT_PASS`: Credentials
- `AMQP_HOST`, `AMQP_PORT`: Connection details

**PHP Settings:**
- `PHP_MEMORY_LIMIT`, `PHP_MAX_EXECUTION_TIME`: Resource limits
- `PHP_UPLOAD_MAX_FILESIZE`, `PHP_POST_MAX_SIZE`: Upload limits

**FrankenPHP Configuration:**
- `FRANKENPHP_CONFIG`: Worker mode configuration string
- `FRANKENPHP_NUM_WORKERS`: Number of worker processes (auto or specific number)
- `SERVER_NAME`: Virtual host name

**Container Mode:**
- `CONTAINER_MODE`: app, worker, or tasker
- `ENABLE_BACKGROUND_WORKER`, `ENABLE_BACKGROUND_TASKER`: Background process flags
- `WORKER_MEMORY_LIMIT`, `WORKER_TIME_LIMIT`, `WORKER_CUSTOM_PARAMS`: Worker configuration
- `TASKER_MEMORY_LIMIT`, `TASKER_TIME_LIMIT`, `TASKER_CUSTOM_PARAMS`: Tasker configuration

**Boot Operations:**
- `COMPILE_THEME_ON_BOOT`: Whether to compile themes on startup (default: true)
- `DAL_REFRESH_ON_BOOT`: Whether to refresh DAL indexes on startup (default: false, increases startup time)
- `WARMUP_CACHE_ON_BOOT`: Whether to warm cache on startup (default: true)
- `RUN_SYSTEM_CHECK`: Whether to run pre-rollout check (default: true)
- `SKIP_DEPLOYMENT`: Skip deployment-helper execution (default: false)

**Shopware Features:**
- `PRODUCT_STREAM_INDEXING`: Enable product stream indexing
- `SHOPWARE_HTTP_CACHE_ENABLED`: Enable built-in HTTP cache
- `SHOPWARE_HTTP_DEFAULT_TTL`: Cache TTL in seconds (default: 7200 = 2 hours)

**S3 Cluster Configuration:**
- `S3_ENDPOINT`: S3 endpoint URL (AWS, MinIO, DigitalOcean Spaces, etc.)
- `S3_REGION`: S3 region
- `S3_ACCESS_KEY`, `S3_SECRET_KEY`: S3 credentials
- `S3_BUCKET_PUBLIC`, `S3_BUCKET_PRIVATE`: Bucket names
- `S3_USE_PATH_STYLE`: Path-style addressing (required for MinIO)
- `CLUSTER_MODE_ACTIVE`: Manual cluster mode flag (auto-detected if S3 is configured)
- `THEME_COMPILE_MODE`: dynamic or static (static required for cluster mode)

**OpenTelemetry:**
- `OTEL_EXPORTER_OTLP_ENDPOINT`: OpenTelemetry collector endpoint
- `OTEL_SERVICE_NAME`: Service name for tracing
- `OTEL_TRACES_SAMPLER`, `OTEL_TRACES_SAMPLER_ARG`: Sampling configuration

### Symfony Package Configurations

**Location**: `rootfs/var/www/html/config/packages/`

These configuration files extend Symfony's default behavior for production optimization. They are based on Symfony's YAML configuration format (https://symfony.com/doc/current/components/yaml.html). All files in this section MUST be placed in the `rootfs/var/www/html/config/packages/` directory to be copied into the container at `/var/www/html/config/packages/`.

#### 1. cache.yaml
**File Path**: `rootfs/var/www/html/config/packages/cache.yaml`  
**Purpose**: Configure Symfony cache pools to use Redis instead of filesystem

**What it achieves:**
- Sets `default_redis_provider` to point to Valkey database 0 with connection pooling (timeout=3s, read_timeout=3s, retry_interval=3s)
- Configures cache adapters:
  - `cache.app`: Application cache (Redis)
  - `cache.system`: System cache (Redis)
  - `cache.http`: HTTP response cache with tag-aware support (invalidate related cache entries)
  - `cache.object`: Entity/object cache (Redis)
  - `cache.state`: State machine cache (Redis)
- Tag-aware cache allows fine-grained invalidation (e.g., invalidate all caches related to a specific product)
- Redis provides shared cache across multiple app instances (essential for horizontal scaling)

**Documentation**: Symfony Cache Component (https://symfony.com/doc/current/cache.html)

#### 2. framework.yaml
**File Path**: `rootfs/var/www/html/config/packages/framework.yaml`  
**Purpose**: Configure Symfony framework components for distributed deployment

**What it achieves:**
- **Session Management**: 
  - Uses Redis as session handler (Valkey database 1)
  - Session lifetime: 1 hour (3600 seconds)
  - Cookie settings: secure (auto), SameSite protection (lax)
  - Enables session sharing across multiple app servers
- **Secrets Management**:
  - Disables Symfony secrets vault (uses environment variables instead)
- **Mailer Integration**:
  - Routes mailer through Messenger (async email sending via RabbitMQ)
- **Messenger (Message Queue)**:
  - Configures AMQP transport using RabbitMQ
  - Connection string: `amqp://user:pass@host:port/%2f` (%2f is URL-encoded /)
  - Auto-setup: Automatically creates queues/exchanges
  - Read timeout: 3 seconds
  - Heartbeat: 60 seconds (keeps connection alive)

**Documentation**: 
- Symfony Session (https://symfony.com/doc/current/session.html)
- Symfony Messenger (https://symfony.com/doc/current/messenger.html)
- Symfony Mailer (https://symfony.com/doc/current/mailer.html)

#### 3. rate_limiter.yaml
**File Path**: `rootfs/var/www/html/config/packages/rate_limiter.yaml`  
**Purpose**: Protect against brute force attacks and API abuse

**What it achieves:**
- **Login Rate Limiter**:
  - Policy: Sliding window (tracks requests over time window)
  - Limit: 5 attempts per 15 minutes
  - Prevents brute force login attacks
- **API Rate Limiter**:
  - Policy: Token bucket (allows burst traffic up to limit)
  - Limit: 3600 requests per hour
  - Protects API endpoints from abuse
- Uses Redis-based locks (`lock.default.factory`) for distributed rate limiting across multiple app instances

**Documentation**: Symfony Rate Limiter (https://symfony.com/doc/current/rate_limiter.html)

#### 4. shopware.yaml
**File Path**: `rootfs/var/www/html/config/packages/shopware.yaml`  
**Purpose**: Configure Shopware-specific features and integrations

**What it achieves:**
- **Redis Connections**:
  - Default connection: Valkey database 2, persistent connection
  - Persistent connection: Same as default (for cart and number ranges)
  - Connection pooling with optimized timeouts
- **Number Range Increment**:
  - Uses Redis for atomic increment operations (order numbers, invoice numbers)
  - Prevents number collisions in multi-instance deployments
- **Cart Storage**:
  - Type: Redis (shared cart across servers)
  - Compression: Enabled with Zstd algorithm (reduces Redis memory usage)
  - Persistent connection for performance
- **HTTP Cache**:
  - Compression: Enabled with Zstd
  - Reverse proxy: Disabled (uses built-in cache instead of Varnish)
  - Varnish X-Key: Disabled
  - Fastly: Disabled
  - TTL configured via environment variable
- **Product Stream Indexing**:
  - Controlled by `PRODUCT_STREAM_INDEXING` environment variable
  - Dynamic product collections based on rules
- **Deployment Settings**:
  - Cluster setup: Controlled by `CLUSTER_MODE_ACTIVE` environment variable
  - Auto-update: **COMPLETELY DISABLED** (version is locked at build time)

**Documentation**: 
- Shopware Configuration Reference (https://developer.shopware.com/docs/guides/hosting/configurations/)
- Shopware HTTP Cache (https://developer.shopware.com/docs/guides/hosting/performance/http-cache)

### Deployment Helper Configuration

**File Path**: `rootfs/var/www/html/.shopware-project.yml`

This file controls the deployment-helper behavior. It MUST be located at exactly `rootfs/var/www/html/.shopware-project.yml` (note the leading dot in the filename) to be copied to `/var/www/html/.shopware-project.yml` in the container where deployment-helper expects it.

**Purpose**: Define deployment hooks, plugin management, and one-time tasks

**What it achieves:**

**Deployment Hooks:**
- `pre`: Commands before any deployment (empty by default)
- `post`: Commands after all deployment tasks
  - Installs assets (`bin/console assets:install`)
  - Conditionally compiles themes (respects `COMPILE_THEME_ON_BOOT`)
  - Conditionally refreshes DAL indexes (respects `DAL_REFRESH_ON_BOOT`)
  - Conditionally warms cache (respects `WARMUP_CACHE_ON_BOOT`)
- `pre-install`: Before first-time installation (empty)
- `post-install`: After first-time installation
  - Installs assets
  - Creates OpenSearch alias and indexes
  - Compiles themes
  - Warms cache
- `pre-update`: Before database updates
  - Creates OpenSearch alias and indexes
- `post-update`: After database updates
  - Installs assets
  - Clears cache
  - Compiles themes
  - Optionally refreshes DAL
  - Warms cache

**Extension Management:**
- **COMPLETELY DISABLED** in production template
- `enabled: false`: No automatic plugin updates
- `exclude: ['*']`: Exclude all plugins from auto-management
- `force-update: []`: Never force update anything
- Reasoning: Plugin updates can break production; all updates should be tested in staging first

**One-Time Tasks:**
- Array of tasks with unique IDs
- Deployment-helper tracks execution (won't run twice)
- Useful for data migrations, initial setup scripts

**Store Configuration:**
- License domain for Shopware Store authentication
- Used when installing commercial plugins via deployment-helper

**Documentation**: Shopware Deployment Helper (https://github.com/shopware/deployment-helper)

### Caddy Web Server Configuration

**File Path**: `rootfs/etc/caddy/Caddyfile`

This file configures the Caddy web server integrated with FrankenPHP. It MUST be located at `rootfs/etc/caddy/Caddyfile` to be copied to `/etc/caddy/Caddyfile` in the container, where Caddy expects its configuration file.

**Purpose**: Define HTTP server behavior, routing, security, and PHP integration

**What it achieves:**

**Global Configuration:**
- Loads global options from `CADDY_GLOBAL_OPTIONS` environment variable
- Configures FrankenPHP worker mode:
  - Worker file: `/var/www/html/public/index.php`
  - Number of workers: `FRANKENPHP_NUM_WORKERS` (default: 2)
  - Environment variable: `APP_RUNTIME_MODE=worker` (tells Symfony to run in worker mode)

**Server Block:**
- Virtual host: `SERVER_NAME` (default: localhost)
- Document root: `/var/www/html/public`
- Compression: Zstd and gzip (Zstd is faster and more efficient)
- Logging: JSON format to stdout (Docker best practice)

**Security Headers:**
- Removes server identification headers (X-Powered-By, Server)
- X-Frame-Options: SAMEORIGIN (prevents clickjacking)
- X-Content-Type-Options: nosniff (prevents MIME sniffing attacks)
- X-XSS-Protection: Enabled with block mode
- Referrer-Policy: strict-origin-when-cross-origin
- Cache-Control for static assets: 1 year (31536000 seconds) with immutable flag
- Cache-Control for HTML/API: No cache (always fetch fresh)

**Health Check Endpoint:**
- `/health` returns 200 OK
- Used by load balancers and Docker health checks

**Access Control:**
- Blocks access to sensitive files:
  - composer.json, composer.lock, package.json, package-lock.json
  - .env files
  - Documentation files (README.md, CHANGELOG.md)
  - Version control (.git)
  - CI/CD files (.gitlab-ci.yml)
  - Docker files (Dockerfile, docker-compose.yml, .dockerignore)
- Returns 403 Forbidden for blocked paths

**Static File Serving:**
- Directly serves static files (CSS, JS, images, fonts, JSON, source maps)
- Bypasses PHP for performance

**PHP Request Handling:**
- Uses `php_server` directive (FrankenPHP integration)
- Resolves root symlinks (Symfony routing compatibility)
- Passes environment variables to PHP process
- Configures PHP settings (memory limit, execution time)
- Fallback routing: All non-static requests go to index.php (Symfony front controller)

**HTTPS Support:**
- Template includes commented HTTPS configuration
- TLS certificate paths configurable
- Production deployments should enable HTTPS

**Documentation**: 
- Caddy Documentation (https://caddyserver.com/docs/caddyfile)
- FrankenPHP Documentation (https://frankenphp.dev/docs/)

## Docker Compose Orchestration

### Standard Deployment

**File Path**: `docker-compose.yml` (in project root)

This file defines the complete multi-container application stack. It MUST be in the project root directory.

**Services:**

1. **shopware-dev** (Main Application)
   - Build configuration: Dockerfile with SHOPWARE_VERSION argument
   - Depends on: mariadb, valkey, rabbitmq (waits for health checks)
   - Ports: 80 (HTTP), 443 (HTTPS)
   - Environment: Extensive environment variables for all components
   - Volumes:
     - `shopware_code`: Application code (populated from image)
     - `shopware_media`: User-uploaded media files
     - `shopware_files`: Private files (invoices, documents)
     - `shopware_theme`: Compiled theme files
     - `shopware_sitemap`: Generated sitemaps
     - `shopware_thumbnail`: Product thumbnails
   - Resource limits: 2 CPU, 2GB RAM (adjust for production)
   - Extra hosts: Adds varnish to /etc/hosts (prevents DNS errors)

2. **shopware-worker-dev** (Message Queue Consumer)
   - Same build as shopware-dev
   - Environment: `CONTAINER_MODE=worker`, `SKIP_DEPLOYMENT=true`
   - No port exposure
   - Shares code and media volumes
   - Replicas: 1 (scale as needed)
   - Resource limits: 1 CPU, 1GB RAM

3. **shopware-tasker-dev** (Scheduled Task Runner)
   - Same build as shopware-dev
   - Environment: `CONTAINER_MODE=tasker`, `SKIP_DEPLOYMENT=true`
   - No port exposure
   - Shares code and media volumes
   - Replicas: 1 (typically 1 instance sufficient)
   - Resource limits: 0.5 CPU, 512MB RAM

4. **mariadb** (Database)
   - Image: `mariadb:10.11`
   - Environment: Database credentials, auto-upgrade enabled
   - Command: Optimized for Docker environment
     - UTF8MB4 character set (full Unicode support)
     - InnoDB buffer pool: 1GB (adjust for production)
     - Max packet size: 128MB (large queries/imports)
     - Log file size: 256MB
     - Flush settings optimized for performance
   - Volume: `mariadb_data` (persistent database storage)
   - Health check: Verifies database is ready and InnoDB initialized
   - Resource limits: 2 CPU, 2GB RAM

5. **valkey** (Redis Replacement)
   - Image: `valkey/valkey:7.2-alpine`
   - Command: 
     - Max memory: 512MB (adjust for production)
     - Eviction policy: LRU (least recently used)
     - Persistence: AOF (append-only file) + snapshot every 60 seconds if 1000 keys changed
   - Volume: `valkey_data` (persistent cache/session storage)
   - Network alias: `redis` (compatibility)
   - Health check: Pings Redis server
   - Resource limits: 1 CPU, 768MB RAM

6. **rabbitmq** (Message Queue)
   - Image: `rabbitmq:3.12-management-alpine`
   - Hostname: shopware-rabbitmq (required for cluster)
   - Environment: User credentials, default vhost
   - Volume: `rabbitmq_data` (persistent queue storage)
   - Ports: 5672 (AMQP), 15672 (Management UI)
   - Health check: Diagnostic ping
   - Resource limits: 1 CPU, 1GB RAM

**Networks:**
- `shopware_network`: Bridge network (all services communicate)

**Volumes:**
- Named volumes for persistent data (database, cache, queues, media)
- Survives container restarts and upgrades

### Swarm/Cluster Deployment

**File Path**: `docker-compose.swarm.yml` (in project root)

This overlay file modifies the configuration for Docker Swarm deployment. It MUST be in the project root directory alongside `docker-compose.yml` to be used as an overlay configuration.

**Purpose**: Enable horizontal scaling and high availability

**Key Differences:**

1. **Image Source**: 
   - Uses pre-built images from registry (not build context)
   - Format: `${DOCKER_REGISTRY}/shopware:${SHOPWARE_VERSION}`

2. **Replication**:
   - shopware-dev: 3 replicas (scalable)
   - shopware-worker-dev: 2 replicas (scalable)
   - shopware-tasker-dev: 1 replica (typically sufficient)

3. **Update Strategy**:
   - Parallelism: 1 (update one replica at a time)
   - Delay: 30 seconds between updates
   - Order: start-first (new container starts before old stops - zero downtime)
   - Failure action: Automatic rollback

4. **Restart Policy**:
   - Condition: on-failure
   - Max attempts: 3
   - Delay: 5 seconds
   - Window: 120 seconds

5. **Volumes**:
   - Removes media volumes (S3 handles storage)
   - Keeps JWT volume only (shared secrets across replicas)

6. **Health Checks**:
   - Extended start period: 60 seconds (more lenient for cluster deployments)

7. **Network**:
   - Uses external overlay network (created separately)
   - Enables cross-host communication

**Deployment Command**:
```
docker stack deploy -c docker-compose.yml -c docker-compose.swarm.yml shopware
```

## System Integration and Data Flow

### Request Lifecycle (HTTP Request)

1. **Client Request**: Browser/API client sends HTTP request
2. **Caddy Server**: Receives request on port 80/443
3. **Static File Check**: If static asset, serve directly from disk
4. **Security Check**: Verify path not blocked
5. **FrankenPHP Worker**: Route to persistent PHP worker process
6. **Symfony Kernel**: Initialize application (cached in memory in worker mode)
7. **Shopware Application**: Process business logic
8. **Database Query**: Fetch data from MariaDB
9. **Cache Check**: Check Redis cache for frequently accessed data
10. **Response Generation**: Render template/JSON
11. **HTTP Cache**: Store response in Redis if cacheable
12. **Response**: Send to client
13. **Worker Persistence**: PHP process remains in memory for next request

### Asynchronous Processing (Message Queue)

1. **Event Trigger**: User action triggers async event (e.g., order placed)
2. **Symfony Messenger**: Dispatches message to async transport
3. **RabbitMQ**: Stores message in queue (async, failed, or low_priority)
4. **Worker Container**: Consumes message from queue
5. **Message Handler**: Processes message (send email, update index, generate invoice)
6. **Acknowledgment**: Worker acknowledges completion to RabbitMQ
7. **Retry Logic**: Failed messages moved to failed queue (manual retry available)

### Scheduled Tasks

1. **Tasker Container**: Runs `scheduled-task:register` to register tasks
2. **Task Execution**: Runs `scheduled-task:run` to execute due tasks
3. **Task Types**: Cleanup operations, index optimization, cart cleanup, etc.
4. **Interval**: Configurable via `TASKER_TIME_LIMIT`
5. **Restart**: Continuous loop with error handling

### Cache Invalidation

1. **Data Change**: Product updated in admin panel
2. **Cache Invalidation**: Shopware invalidates related cache tags
3. **Redis**: Removes cached entries by tag (tag-aware cache)
4. **HTTP Cache**: Invalidates cached responses for affected pages
5. **Next Request**: Cache miss, fresh data fetched, cache repopulated

### File Storage

**Single-Server Mode:**
1. File uploaded via admin panel
2. Symfony Flysystem: Stores file in local filesystem
3. Docker volume: Persists file across container restarts
4. Public URL: Served directly by Caddy

**Cluster Mode:**
1. File uploaded via admin panel
2. Symfony Flysystem: Stores file in S3 bucket
3. S3 Storage: File available to all app instances
4. Public URL: Points to S3 CDN URL
5. Theme assets: Pre-compiled and uploaded to S3 during deployment

### Session Management

1. User logs in via storefront/admin
2. Symfony Security: Creates session
3. Session Storage: Stored in Redis database 1 (not in PHP files)
4. Session Cookie: Set with secure and SameSite protection
5. Subsequent Requests: Session retrieved from Redis (works across all app instances)
6. Logout: Session invalidated in Redis

## Deployment Strategy and Lifecycle

### Initial Deployment

1. **Configuration**: Copy `env.example` to `.env`, customize variables
2. **Image Build**: Run `docker compose build` (Shopware installed during build)
3. **Start Services**: Run `docker compose up -d`
4. **Health Checks**: Docker waits for database, Redis, RabbitMQ to be healthy
5. **Container Start**: Entrypoint script runs
6. **Environment Validation**: Check all required variables present
7. **Permission Setup**: Set ownership and permissions
8. **Cache Clearing**: Remove Symfony cache
9. **Deployment Helper**: Detects empty database, runs `system:install`
10. **Admin User**: Creates admin user (credentials from .env)
11. **Assets Installation**: Copies assets to public directory
12. **Theme Compilation**: Compiles Storefront theme
13. **Cache Warmup**: Pre-generates cache entries
14. **System Check**: Verifies system health
15. **FrankenPHP Start**: Application accepts traffic
16. **Access**: Shop available at http://localhost

### Version Upgrade

1. **Update Version**: Change `SHOPWARE_VERSION` in .env (e.g., v6.6.11.0)
2. **Rebuild Image**: Run `docker compose build --no-cache`
3. **Stop Containers**: Run `docker compose down` (or use rolling update in Swarm)
4. **Start New Version**: Run `docker compose up -d`
5. **Deployment Helper**: Detects existing database, runs `system:update` (migrations)
6. **Migration Execution**: Applies database schema changes
7. **Assets/Theme/Cache**: Re-installed, re-compiled, re-warmed
8. **System Check**: Verifies upgrade successful
9. **Application Ready**: New version serving traffic
10. **Database Preserved**: All data remains intact

### Plugin Installation

**Manual Installation:**
1. Run `docker compose exec shopware-dev composer require store.shopware.com/plugin-name`
2. Run `docker compose exec shopware-dev bin/console plugin:refresh`
3. Run `docker compose exec shopware-dev bin/console plugin:install --activate PluginName`

**Via Deployment Helper:**
1. Place plugin in `custom/plugins/` directory (in Docker volume)
2. Restart container: `docker compose restart shopware-dev`
3. Deployment helper detects new plugin, installs and activates automatically

**Commercial Plugins:**
1. Set Shopware Store credentials in .env:
   - `SHOPWARE_STORE_ACCOUNT_EMAIL`
   - `SHOPWARE_STORE_ACCOUNT_PASSWORD`
   - `SHOPWARE_STORE_LICENSE_DOMAIN`
2. Deployment helper authenticates with Shopware Store
3. Downloads and installs licensed plugins

### Scaling (Cluster Mode)

**Prerequisites:**
1. Configure S3 storage (set all S3_* variables in .env)
2. Set `CLUSTER_MODE_ACTIVE=1`
3. Set `THEME_COMPILE_MODE=static`
4. Use external managed services (database, Redis, RabbitMQ)

**Horizontal Scaling:**
1. Deploy to Docker Swarm: `docker stack deploy -c docker-compose.yml -c docker-compose.swarm.yml shopware`
2. Scale app servers: `docker service scale shopware_shopware-dev=5`
3. Scale workers: `docker service scale shopware_shopware-worker-dev=10`
4. Load balancer distributes traffic (Traefik, nginx, HAProxy)
5. Redis-based sessions ensure consistent user experience
6. S3 storage ensures all instances serve same files
7. Distributed locks prevent race conditions

**Zero-Downtime Updates:**
1. Build new image with updated version
2. Push to registry: `docker push registry.example.com/shopware:v6.6.11.0`
3. Update service: `docker service update --image registry.example.com/shopware:v6.6.11.0 shopware_shopware-dev`
4. Swarm performs rolling update (start-first strategy):
   - Start new container with new image
   - Wait for health check to pass
   - Stop old container
   - Repeat for each replica
5. No downtime: Always at least one healthy instance serving traffic

## Monitoring and Observability

### Health Checks

**Application Health:**
- Endpoint: `/api/_info/health-check`
- Verifies: Database connectivity, Redis connectivity, Shopware core health
- Used by: Docker health checks, load balancers, monitoring systems

**Container Health:**
- Endpoint: `/health` (Caddy)
- Simple 200 OK response
- Verifies: Web server is running

**Pre-Rollout Check:**
- Command: `php bin/console system:check -c pre_rollout`
- Verifies: PHP extensions, configuration, file permissions, service connectivity
- Runs: Before accepting traffic (exits container on failure)

### OpenTelemetry Integration

**Purpose**: Distributed tracing and observability

**Configuration:**
- `OTEL_EXPORTER_OTLP_ENDPOINT`: OpenTelemetry collector URL
- `OTEL_SERVICE_NAME`: Service identifier in traces
- `OTEL_TRACES_SAMPLER`: Sampling strategy (e.g., parentbased_traceidratio)
- `OTEL_TRACES_SAMPLER_ARG`: Sampling rate (e.g., 0.1 = 10%)

**What it provides:**
- Request tracing across services
- Performance bottleneck identification
- Error tracking and debugging
- Dependency mapping

**Integration:**
- Built into FrankenPHP base image (shopware/docker-base:8.3-frankenphp-otel)
- Automatic instrumentation for PHP, Symfony, database queries
- Traces exported to collector (Jaeger, Zipkin, etc.)

### Logging

**Application Logs:**
- Location: `/var/www/html/var/log/`
- Format: Symfony Monolog format
- Output: Files and stdout (Docker best practice)
- Levels: Configurable via `LOG_LEVEL` environment variable

**Web Server Logs:**
- Format: JSON (structured logging)
- Output: stdout (captured by Docker)
- Includes: Request method, path, status, response time, client IP

**Worker Logs:**
- Output: stdout
- Includes: Message processing, errors, retry attempts

**Collection:**
- Docker: `docker compose logs -f shopware-dev`
- Production: Centralized logging (ELK, Loki, CloudWatch, etc.)

## Security Considerations

### Secrets Management
- All passwords and secrets configured via environment variables
- Default credentials MUST be changed in production
- `.env` file never committed to version control (.gitignore)
- JWT keys generated automatically on first run

### Network Security
- Internal services (database, Redis, RabbitMQ) not exposed publicly in production
- Only HTTP/HTTPS ports exposed
- Docker network isolation (services only accessible within network)
- Extra hosts configuration prevents DNS leakage

### Application Security
- Rate limiting on login endpoint (5 attempts per 15 minutes)
- Rate limiting on API endpoints (3600 requests per hour)
- Security headers (XSS protection, frame options, content type sniffing)
- Secure cookies (SameSite protection, secure flag in production)
- Session timeout (1 hour)

### File System Security
- Sensitive files blocked by Caddy (.env, composer files, Docker files)
- Proper permissions (775) on writable directories
- Non-root user (www-data) for PHP execution
- Privilege separation (entrypoint runs as root, switches to www-data)

### Update Management
- Auto-updates COMPLETELY DISABLED (prevents supply chain attacks)
- All updates manually tested in staging before production
- Version locked at build time (immutable infrastructure)
- Plugin updates disabled by deployment-helper

## Performance Optimization

### FrankenPHP Worker Mode
- PHP application stays in memory between requests
- No repeated bootstrap overhead (Symfony kernel cached)
- Opcache optimization for persistent process
- Configurable worker count (auto-scales based on CPU cores)

### Redis Caching
- Multiple cache levels:
  - Opcache: PHP bytecode cache
  - Symfony cache pools: Application data
  - HTTP cache: Full page responses
  - Session cache: User sessions
  - Entity cache: Database query results
- Compression: Zstd algorithm (faster than gzip, better compression)
- Connection pooling: Persistent Redis connections

### Database Optimization
- InnoDB buffer pool: 1GB (adjust based on RAM)
- Query cache: Enabled
- Optimized flush settings: Balance between performance and durability
- Connection pooling: Reuse database connections

### Static Asset Optimization
- Long cache headers: 1 year for static assets (CSS, JS, images, fonts)
- Compression: Zstd and gzip
- Direct serving: Caddy serves static files without PHP
- CDN-ready: S3 URLs can be used with CloudFront, Fastly, etc.

### Theme Compilation
- Dynamic mode (single-server): Compile on-demand, cache compiled files
- Static mode (cluster): Pre-compile during deployment, serve from S3
- Only active themes compiled (not all installed themes)

### Resource Limits
- Container limits prevent resource exhaustion
- Worker memory limits prevent runaway processes
- Worker time limits prevent infinite loops
- Database query timeouts prevent long-running queries

## Troubleshooting and Maintenance

### Common Issues

**Container Won't Start:**
- Check logs: `docker compose logs shopware-dev`
- Verify environment variables: All required variables set?
- Check dependencies: Are database, Redis, RabbitMQ healthy?
- Rebuild image: `docker compose build --no-cache`

**Database Connection Errors:**
- Verify credentials in .env
- Check database container: `docker compose ps mariadb`
- Test connectivity: `docker compose exec shopware-dev nc -zv mariadb 3306`
- Check DATABASE_URL format

**Permission Issues:**
- Entrypoint script handles permissions automatically
- Manual fix: `docker compose exec shopware-dev chown -R www-data:www-data /var/www/html/var`
- Check volume mounts: Permissions lost on volume recreation?

**OpenSearch Not Working:**
- Increase vm.max_map_count: `sudo sysctl -w vm.max_map_count=262144`
- Make permanent: Add to /etc/sysctl.conf

**Cache Issues:**
- Clear Symfony cache: `docker compose exec shopware-dev bin/console cache:clear`
- Clear Redis cache: `docker compose exec valkey valkey-cli FLUSHALL`
- Clear HTTP cache: `docker compose exec shopware-dev bin/console http:cache:clear`

**Theme Not Compiling:**
- Check Node.js availability: `docker compose exec shopware-dev node -v`
- Manual compilation: `docker compose exec shopware-dev bin/console theme:compile`
- Check COMPILE_THEME_ON_BOOT setting

**Worker Not Processing:**
- Check worker logs: `docker compose logs -f shopware-worker-dev`
- Verify RabbitMQ connectivity: `docker compose exec shopware-dev nc -zv rabbitmq 5672`
- Check RabbitMQ queues: http://localhost:15672

### Maintenance Operations

**Database Backup:**
```
docker compose exec mariadb mysqldump -uroot -p[ROOT_PASSWORD] shopware > backup.sql
```

**Database Restore:**
```
docker compose exec -T mariadb mysql -uroot -p[ROOT_PASSWORD] shopware < backup.sql
```

**Clear All Caches:**
```
docker compose exec shopware-dev rm -rf var/cache/*
docker compose exec shopware-dev bin/console cache:clear
```

**Refresh Indexes:**
```
docker compose exec shopware-dev bin/console dal:refresh:index
docker compose exec shopware-dev bin/console es:index
```

**Run Migrations Manually:**
```
docker compose exec shopware-dev bin/console database:migrate --all core
```

**Access Container Shell:**
```
docker compose exec shopware-dev bash
```

## CI/CD Integration

### GitLab CI Example

**Strategy:**
1. Build image with specific Shopware version
2. Tag image with commit SHA and version
3. Push to container registry
4. Deploy to staging environment
5. Run automated tests
6. Promote to production (manual trigger)

**Pipeline Stages:**
- Build: Create Docker image with locked Shopware version
- Test: Run unit tests, integration tests, security scans
- Deploy Staging: Deploy to staging cluster, run smoke tests
- Deploy Production: Manual approval, rolling update with health checks

### Blue-Green Deployment

**Strategy:**
1. Deploy new version (green) alongside old version (blue)
2. Run health checks and smoke tests on green
3. Switch load balancer to green
4. Monitor metrics and error rates
5. Keep blue running for quick rollback
6. Decommission blue after validation period

**Environment Variable:**
- `BLUE_GREEN_DEPLOYMENT`: Set to 1 to enable blue-green mode
- Shopware configuration adjusts behavior for blue-green deployments

## Technology Decision Rationale

### Why FrankenPHP?
- **Performance**: Worker mode keeps application in memory (10x faster than PHP-FPM)
- **Simplicity**: Single binary includes web server and PHP runtime
- **Modern**: Built on Caddy (automatic HTTPS, modern HTTP/2 and HTTP/3 support)
- **Official Support**: Shopware provides official base image with OpenTelemetry

### Why Valkey over Redis?
- **Open Source**: Fully open-source fork of Redis (Redis changed license)
- **Compatibility**: Drop-in replacement for Redis (same commands)
- **Community**: Active development community
- **Future-Proof**: Not subject to license changes

### Why RabbitMQ over other queues?
- **Reliability**: Mature message broker with strong durability guarantees
- **Symfony Integration**: Native support in Symfony Messenger
- **Management UI**: Built-in web interface for monitoring
- **Shopware Default**: Recommended by Shopware documentation

### Why Docker Volumes over Bind Mounts?
- **Performance**: Docker volumes faster than bind mounts (especially on Windows/Mac)
- **Portability**: Works identically across all platforms
- **Isolation**: Better isolation between host and container
- **Development Option**: Bind mounts still available for live debugging

### Why Build-Time Installation?
- **Speed**: Container starts in seconds (no composer install at runtime)
- **Predictability**: Same Shopware version in every container from same image
- **CI/CD Ready**: Can pre-load data, pre-compile themes
- **Immutable Infrastructure**: Version locked, no runtime changes

### Why Disable Auto-Updates?
- **Stability**: Updates can break production; all changes should be tested
- **Control**: Full control over when and how updates are applied
- **Security**: Prevents supply chain attacks via compromised packages
- **Compliance**: Audit trail of all version changes

## Extension Points and Customization

### Adding Custom Plugins

**During Build:**
1. Copy plugin to `rootfs/var/www/html/custom/plugins/PluginName`
2. Rebuild image: `docker compose build`
3. Deployment helper installs plugin automatically on next start

**At Runtime:**
1. Use Composer: `docker compose exec shopware-dev composer require plugin-package`
2. Or copy plugin to custom/plugins in Docker volume
3. Restart container to trigger deployment helper

### Custom Symfony Configurations

1. Create YAML file in `rootfs/var/www/html/config/packages/your_config.yaml`
2. Follow Symfony configuration format
3. Rebuild image: `docker compose build`
4. Configuration applied on next container start

### Custom Deployment Hooks

1. Edit `rootfs/var/www/html/.shopware-project.yml`
2. Add commands to hooks section:
   - pre: Before deployment
   - post: After deployment
   - pre-install: Before first install
   - post-install: After first install
   - pre-update: Before updates
   - post-update: After updates
3. Commands executed by deployment-helper

### Environment-Specific Configuration

1. Create separate .env files:
   - .env.staging
   - .env.production
2. Load appropriate file:
   - `docker compose --env-file .env.production up -d`
3. Or use Docker Swarm configs/secrets

### Custom Entrypoint Logic

1. Edit `rootfs/usr/local/bin/docker-entrypoint.sh`
2. Add custom initialization logic in appropriate section
3. Ensure script remains portable and doesn't break existing functionality
4. Rebuild image

## Documentation References

### Shopware
- Developer Documentation: https://developer.shopware.com/
- Hosting Guide: https://developer.shopware.com/docs/guides/hosting/
- Performance: https://developer.shopware.com/docs/guides/hosting/performance/
- Configuration: https://developer.shopware.com/docs/guides/hosting/configurations/
- Deployment Helper: https://github.com/shopware/deployment-helper

### Symfony
- Framework Documentation: https://symfony.com/doc/current/index.html
- Cache Component: https://symfony.com/doc/current/cache.html
- Session Management: https://symfony.com/doc/current/session.html
- Messenger Component: https://symfony.com/doc/current/messenger.html
- Rate Limiter: https://symfony.com/doc/current/rate_limiter.html
- Lock Component: https://symfony.com/doc/current/components/lock.html
- YAML Format: https://symfony.com/doc/current/components/yaml.html

### FrankenPHP
- Main Documentation: https://frankenphp.dev/
- Worker Mode: https://frankenphp.dev/docs/worker/
- Docker Images: https://frankenphp.dev/docs/docker/

### Caddy
- Documentation: https://caddyserver.com/docs/
- Caddyfile: https://caddyserver.com/docs/caddyfile

### Docker
- Docker Documentation: https://docs.docker.com/
- Docker Compose: https://docs.docker.com/compose/
- Docker Swarm: https://docs.docker.com/engine/swarm/
- Best Practices: https://docs.docker.com/develop/dev-best-practices/

### Database & Caching
- MariaDB Documentation: https://mariadb.org/documentation/
- Valkey Documentation: https://valkey.io/
- Redis Commands: https://redis.io/commands/ (Valkey compatible)

### Message Queue
- RabbitMQ Documentation: https://www.rabbitmq.com/documentation.html
- AMQP Protocol: https://www.rabbitmq.com/tutorials/amqp-concepts.html

### Search
- OpenSearch Documentation: https://opensearch.org/docs/

### Observability
- OpenTelemetry: https://opentelemetry.io/
- OpenTelemetry PHP: https://github.com/open-telemetry/opentelemetry-php

## Summary

This project provides a **production-ready containerization solution** for Shopware 6 e-commerce platform with the following key characteristics:

1. **High Performance**: FrankenPHP worker mode, Redis caching, persistent connections
2. **Scalability**: Horizontal scaling via Docker Swarm, shared S3 storage, distributed sessions
3. **Reliability**: Health checks, graceful shutdown, automatic restarts, rollback support
4. **Security**: Rate limiting, security headers, no auto-updates, principle of least privilege
5. **Maintainability**: Immutable infrastructure, clear separation of concerns, comprehensive logging
6. **Flexibility**: Single-server or cluster mode, multiple container modes, extensive configuration options
7. **Developer-Friendly**: Includes debugging tools (Composer, NPM), clear documentation, sensible defaults

The architecture is designed to work equally well for:
- **Development**: Fast iteration with bind mounts and live debugging
- **Staging**: Testing with production-like configuration
- **Production**: High availability with load balancing and zero-downtime updates
- **Clusters**: Multi-server deployments with S3, Redis, and load balancers

All components are based on official, well-documented technologies with strong community support and long-term viability.
