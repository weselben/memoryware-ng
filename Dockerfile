# Shopware 6 Production Docker Image with FrankenPHP Worker Mode
# Base: shopware/docker-base:8.3-frankenphp-otel

# ==============================================================================
# Base Stage - Official Shopware FrankenPHP with OpenTelemetry
# ==============================================================================
FROM shopware/docker-base:8.3-frankenphp-otel AS base

# Switch to root to install packages
USER root

# Install base dependencies
RUN apt-get update && apt-get install -y \
    git \
    unzip \
    curl \
    wget \
    gnupg \
    ca-certificates \
    supervisor \
    gosu \
    && rm -rf /var/lib/apt/lists/*

# Verify required PHP extensions for Shopware 6
# These extensions are already included in the shopware/docker-base:8.3-frankenphp-otel image
# but we verify them here to ensure compatibility and catch any base image changes
RUN set -eux; \
    echo "Verifying PHP extensions required for Shopware 6..."; \
    REQUIRED_EXTENSIONS="amqp apcu bcmath curl dom fileinfo gd gmp iconv intl json libxml mbstring openssl pcre pdo pdo_mysql phar simplexml soap xml zip zlib zstd redis"; \
    MISSING_EXTENSIONS=""; \
    for ext in $REQUIRED_EXTENSIONS; do \
        if ! php -m | grep -qi "^$ext$"; then \
            MISSING_EXTENSIONS="$MISSING_EXTENSIONS $ext"; \
        fi; \
    done; \
    if [ -n "$MISSING_EXTENSIONS" ]; then \
        echo "ERROR: Missing PHP extensions:$MISSING_EXTENSIONS"; \
        exit 1; \
    fi; \
    echo "✓ All required PHP extensions are installed"; \
    php -v

# ==============================================================================
# Builder Stage - Install development tools
# ==============================================================================
FROM base AS builder

# Install Node.js 22.x from NodeSource repository
RUN curl -fsSL https://deb.nodesource.com/setup_22.x | bash - && \
    apt-get install -y nodejs && \
    rm -rf /var/lib/apt/lists/*

# Install Composer 2.x
COPY --from=composer:2 /usr/bin/composer /usr/bin/composer

# Verify installations
RUN php -v && composer --version && node -v && npm -v

# ==============================================================================
# Installer Stage - Install Shopware during build
# ==============================================================================
FROM builder AS installer

WORKDIR /tmp/shopware

# ==============================================================================
# VERSION LOCK: Shopware version is LOCKED at build time
# ==============================================================================
# To update Shopware:
#   1. Change SHOPWARE_VERSION below
#   2. Rebuild image: docker compose build --no-cache
#   3. Deploy new image
# NO runtime auto-updates will occur - version is immutable after build
# ==============================================================================
ARG SHOPWARE_VERSION=v6.6.10.6

# Create Shopware project during build time with LOCKED version
RUN composer create-project \
    "shopware/production:${SHOPWARE_VERSION}" \
    /tmp/shopware \
    --no-interaction \
    --no-dev \
    --prefer-dist \
    --ignore-platform-reqs

# Install deployment-helper, Docker utilities, S3 adapter, and AMQP messenger
RUN cd /tmp/shopware && \
    composer require \
        shopware/deployment-helper \
        shopware/docker \
        league/flysystem-aws-s3-v3:"^3.0" \
        symfony/amqp-messenger \
    --no-interaction \
    --prefer-dist \
    --ignore-platform-reqs

# Note: Frontend assets are pre-built in production packages
# Build scripts (build:js:admin, build:js:storefront) only exist with --dev dependencies

# ==============================================================================
# Runtime Stage - Production-ready with debugging capabilities
# ==============================================================================
FROM base AS runtime

# Install Node.js 22.x (needed for theme compilation and asset building)
RUN curl -fsSL https://deb.nodesource.com/setup_22.x | bash - && \
    apt-get install -y nodejs && \
    rm -rf /var/lib/apt/lists/*

# Copy Composer from builder
COPY --from=builder /usr/bin/composer /usr/bin/composer

# Set working directory
WORKDIR /var/www/html

# Create necessary directories with proper permissions (run as root)
RUN mkdir -p \
    /var/www/html/var/cache \
    /var/www/html/var/log \
    /var/www/html/public/media \
    /var/www/html/public/thumbnail \
    /var/www/html/public/sitemap \
    /var/www/html/files \
    /var/www/html/config/jwt \
    && chown -R www-data:www-data /var/www/html

# Copy pre-installed Shopware from installer stage
COPY --from=installer --chown=www-data:www-data /tmp/shopware /var/www/html

# Copy configuration files from rootfs/ (mirrors container filesystem structure)
# Note: Files in rootfs/ will OVERWRITE files from the Shopware installation
# This allows prepopulating or customizing configurations:
#   - Symfony bundle configs in /var/www/html/config/packages/
#   - Caddy configuration in /etc/caddy/Caddyfile
#   - Shopware project config in /var/www/html/.shopware-project.yml
COPY rootfs/ /

# Set proper permissions for copied files
RUN chown -R www-data:www-data /var/www/html/.shopware-project.yml /var/www/html/config /etc/caddy/Caddyfile && \
    chmod 755 /usr/local/bin/docker-entrypoint.sh

# Environment variables for FrankenPHP worker mode
ENV FRANKENPHP_CONFIG="worker /var/www/html/public/index.php" \
    SERVER_NAME=":80" \
    CADDY_GLOBAL_OPTIONS="" \
    PHP_MEMORY_LIMIT="512M" \
    PHP_MAX_EXECUTION_TIME="300" \
    PHP_UPLOAD_MAX_FILESIZE="128M" \
    PHP_POST_MAX_SIZE="128M"

# Health check
HEALTHCHECK --interval=30s --timeout=3s --start-period=40s --retries=3 \
    CMD curl -f http://localhost/api/_info/health-check || exit 1

# Expose ports
EXPOSE 80 443

# Entrypoint runs as root to set permissions, then switches to www-data
# USER directive removed - handled by entrypoint script using gosu

# Use custom entrypoint
ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]

# Default command: start FrankenPHP
CMD ["frankenphp", "run", "--config", "/etc/caddy/Caddyfile"]
