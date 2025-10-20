#!/bin/bash
set -e

# ==============================================================================
# Shopware 6 Docker Entrypoint Script
# ==============================================================================
# This script handles the initialization and startup of the Shopware container

# Configure Composer for Windows filesystem compatibility
export COMPOSER_DISABLE_XDEBUG_WARN=1
export COMPOSER_ALLOW_SUPERUSER=1
export COMPOSER_NO_INTERACTION=1

echo "=================================================="
echo "Shopware 6 FrankenPHP Production Container"
echo "=================================================="

# ==============================================================================
# Helper Functions
# ==============================================================================

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

log_info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# ==============================================================================
# Verify Environment Variables
# ==============================================================================
verify_env_vars() {
    log_info "Verifying environment variable configuration..."
    
    # These should all be set by docker-compose.yml
    log_info "REDIS_URL: ${REDIS_URL}"
    log_info "LOCK_DSN: ${LOCK_DSN}"
    log_info "CLUSTER_MODE_ACTIVE: ${CLUSTER_MODE_ACTIVE}"
    
    log_info "✓ Environment variables verified"
}

# ==============================================================================
# Log Deployment Mode
# ==============================================================================
log_deployment_mode() {
    log_info "Logging deployment mode configuration..."
    
    # Check if S3 is configured (all required vars present and not empty)
    local s3_configured=true
    local s3_required_vars=("S3_ENDPOINT" "S3_REGION" "S3_ACCESS_KEY" "S3_SECRET_KEY" "S3_BUCKET_PUBLIC" "S3_BUCKET_PRIVATE")
    
    for var in "${s3_required_vars[@]}"; do
        if [ -z "${!var}" ]; then
            s3_configured=false
            break
        fi
    done
    
    echo "=========================================="
    if [ "$s3_configured" = true ] && [ "${CLUSTER_MODE_ACTIVE}" = "1" ]; then
        # =========================================
        # CLUSTER MODE (Multi-Server with S3)
        # =========================================
        log_info "🚀 CLUSTER MODE ACTIVE"
        log_info "=========================================="
        log_info "S3 Storage: ${S3_ENDPOINT}"
        log_info "Public bucket: ${S3_BUCKET_PUBLIC}"
        log_info "Private bucket: ${S3_BUCKET_PRIVATE}"
        log_info "Region: ${S3_REGION}"
        log_info "Filesystem: ${S3_FILESYSTEM_PUBLIC}"
        log_info "Theme mode: ${THEME_COMPILE_MODE}"
    else
        # =========================================
        # SINGLE-SERVER MODE (Local Filesystem)
        # =========================================
        log_info "💻 SINGLE-SERVER MODE"
        log_info "=========================================="
        log_info "Filesystem: ${S3_FILESYSTEM_PUBLIC}"
        log_info "Theme mode: ${THEME_COMPILE_MODE}"
    fi
    echo "=========================================="
}

# ==============================================================================
# Validate Required Environment Variables
# ==============================================================================
validate_env_vars() {
    log_info "Validating required environment variables..."
    
    local required_vars=(
        "REDIS_HOST:Redis hostname"
        "REDIS_PORT:Redis port"
        "RABBITMQ_DEFAULT_USER:RabbitMQ username"
        "RABBITMQ_DEFAULT_PASS:RabbitMQ password"
        "AMQP_HOST:AMQP hostname"
        "AMQP_PORT:AMQP port"
        "PRODUCT_STREAM_INDEXING:Product stream indexing flag"
    )
    
    local missing_vars=()
    
    for var_desc in "${required_vars[@]}"; do
        local var_name="${var_desc%%:*}"
        local var_description="${var_desc##*:}"
        
        if [ -z "${!var_name}" ]; then
            missing_vars+=("$var_name ($var_description)")
        fi
    done
    
    if [ ${#missing_vars[@]} -gt 0 ]; then
        log_error "Missing required environment variables:"
        for var in "${missing_vars[@]}"; do
            log_error "  - $var"
        done
        log_error "Please check your .env file and docker-compose.yml configuration"
        exit 1
    fi
    
    log_info "✓ All required environment variables are set"
}

# ==============================================================================
# Wait for Database to be Ready
# ==============================================================================
wait_for_database() {
    log_info "Database dependency handled by docker-compose health checks"
    # Docker-compose ensures database is healthy before starting this container
    # No manual check needed
}

# ==============================================================================
# Wait for Other Services
# ==============================================================================
wait_for_services() {
    log_info "All service dependencies handled by docker-compose health checks"
    # Docker-compose ensures all dependent services are healthy before starting
}

# ==============================================================================
# Check if Shopware is Installed
# ==============================================================================
is_shopware_installed() {
    if [ -f "/var/www/html/public/index.php" ] && [ -f "/var/www/html/bin/console" ]; then
        return 0
    else
        return 1
    fi
}



# ==============================================================================
# Set Proper Permissions
# ==============================================================================
set_permissions() {
    log_info "Setting proper permissions..."
    
    # Add varnish hostname to /etc/hosts to prevent DNS errors (only if running as root)
    if [ "$(id -u)" = "0" ] && ! grep -q "varnish" /etc/hosts; then
        echo "127.0.0.1 varnish" >> /etc/hosts
        log_info "Added varnish to /etc/hosts"
    fi
    
    # Ensure directories exist and have correct permissions
    mkdir -p var/cache var/log public/media public/thumbnail public/sitemap public/theme files config/jwt
    
    # Set ownership (only if running as root)
    if [ "$(id -u)" = "0" ]; then
        # Set ownership recursively and ensure directories are writable
        chown -R www-data:www-data /var/www/html/var
        chown -R www-data:www-data /var/www/html/public/media
        chown -R www-data:www-data /var/www/html/public/thumbnail
        chown -R www-data:www-data /var/www/html/public/sitemap
        chown -R www-data:www-data /var/www/html/public/theme
        chown -R www-data:www-data /var/www/html/files
        chown -R www-data:www-data /var/www/html/config/jwt
        
        # Ensure write permissions
        chmod -R 775 /var/www/html/var
        chmod -R 775 /var/www/html/public/media
        chmod -R 775 /var/www/html/public/thumbnail
        chmod -R 775 /var/www/html/public/sitemap
        chmod -R 775 /var/www/html/public/theme
        chmod -R 775 /var/www/html/files
        chmod -R 775 /var/www/html/config/jwt
    fi
    
    log_info "Permissions set!"
}

# ==============================================================================
# Display System Information
# ==============================================================================
display_info() {
    echo ""
    echo "=================================================="
    log_info "System Information:"
    echo "=================================================="
    log_info "PHP Version: $(php -v | head -n 1)"
    log_info "Composer Version: $(composer --version 2>/dev/null || echo 'Not available')"
    log_info "Node.js Version: $(node -v 2>/dev/null || echo 'Not available')"
    log_info "NPM Version: $(npm -v 2>/dev/null || echo 'Not available')"
    log_info "App Environment: ${APP_ENV:-not set}"
    log_info "Container Mode: ${CONTAINER_MODE:-app}"
    log_info "FrankenPHP Worker Mode: ${FRANKENPHP_CONFIG:-not configured}"
    echo "=================================================="
    echo ""
}

# ==============================================================================
# Run System Pre-Rollout Check
# ==============================================================================
run_system_check() {
    # Skip for worker/tasker containers
    if [ "${CONTAINER_MODE}" = "worker" ] || [ "${CONTAINER_MODE}" = "tasker" ]; then
        return 0
    fi
    
    if [ "${RUN_SYSTEM_CHECK}" = "true" ]; then
        log_info "Running system pre-rollout check..."
        if ! php bin/console system:check -c pre_rollout; then
            log_error "System check failed! Container will exit."
            log_error "Set RUN_SYSTEM_CHECK=false to skip this check (not recommended for production)"
            exit 1
        fi
        log_info "✓ System check passed"
    else
        log_warn "System check skipped (RUN_SYSTEM_CHECK=false)"
    fi
}

# ==============================================================================
# Note: Shopware-specific conditional operations (theme compile, DAL refresh,
# cache warmup) are now handled by deployment-helper hooks in .shopware-project.yml
# This keeps all Shopware commands together for better maintainability.
# ==============================================================================

# ==============================================================================
# Start Worker Process
# ==============================================================================
start_worker() {
    log_info "Starting messenger worker..."
    log_info "Memory Limit: ${WORKER_MEMORY_LIMIT}"
    log_info "Time Limit: ${WORKER_TIME_LIMIT}s"
    
    while true; do
        log_info "Worker process starting..."
        php bin/console messenger:consume async failed low_priority \
            --memory-limit="${WORKER_MEMORY_LIMIT}" \
            --time-limit="${WORKER_TIME_LIMIT}" \
            ${WORKER_CUSTOM_PARAMS}
        
        EXIT_CODE=$?
        if [ $EXIT_CODE -ne 0 ]; then
            log_error "Worker process exited with code $EXIT_CODE. Restarting in 5s..."
            sleep 5
        else
            log_info "Worker process completed normally. Restarting..."
            sleep 1
        fi
    done
}

# ==============================================================================
# Start Tasker Process
# ==============================================================================
start_tasker() {
    log_info "Starting scheduled task runner..."
    log_info "Memory Limit: ${TASKER_MEMORY_LIMIT}"
    log_info "Time Limit: ${TASKER_TIME_LIMIT}s"
    
    while true; do
        log_info "Registering scheduled tasks..."
        php bin/console scheduled-task:register || log_warn "Task registration failed"
        
        log_info "Running scheduled tasks..."
        php bin/console scheduled-task:run \
            --memory-limit="${TASKER_MEMORY_LIMIT}" \
            --time-limit="${TASKER_TIME_LIMIT}" \
            ${TASKER_CUSTOM_PARAMS}
        
        EXIT_CODE=$?
        if [ $EXIT_CODE -ne 0 ]; then
            log_error "Tasker process exited with code $EXIT_CODE. Restarting in 5s..."
            sleep 5
        else
            log_info "Tasker process completed. Waiting before next run..."
            sleep 1
        fi
    done
}

# ==============================================================================
# Graceful Shutdown Handler
# ==============================================================================
graceful_shutdown() {
    log_info "Received shutdown signal, performing cleanup..."
    
    # Run cart migration for app containers
    if [ "${CONTAINER_MODE}" = "app" ] || [ -z "${CONTAINER_MODE}" ]; then
        log_info "Running cart migration..."
        php bin/console cart:migrate 2>/dev/null || log_warn "Cart migration failed or not needed"
    fi
    
    # Kill background processes gracefully
    if [ -n "$WORKER_PID" ]; then
        log_info "Stopping background worker (PID: $WORKER_PID)..."
        kill -TERM "$WORKER_PID" 2>/dev/null || true
        wait "$WORKER_PID" 2>/dev/null || true
    fi
    
    if [ -n "$TASKER_PID" ]; then
        log_info "Stopping background tasker (PID: $TASKER_PID)..."
        kill -TERM "$TASKER_PID" 2>/dev/null || true
        wait "$TASKER_PID" 2>/dev/null || true
    fi
    
    log_info "Shutdown complete. Goodbye!"
    exit 0
}

# ==============================================================================
# Clear Symfony Cache
# ==============================================================================
clear_symfony_cache() {
    log_info "Clearing Symfony cache..."
    
    # Clear cache to ensure environment variables are reloaded
    rm -rf /var/www/html/var/cache/* || true
    
    log_info "✓ Symfony cache cleared"
}

# Set up signal handlers
trap graceful_shutdown SIGTERM SIGINT

# ==============================================================================
# Main Execution
# ==============================================================================

# If we are running as root, restart as www-data user
if [ "$(id -u)" = "0" ]; then
    log_info "Switching to www-data user..."
    exec gosu www-data "$0" "$@"
fi

log_info "Starting initialization..."

# Validate environment variables
validate_env_vars

# Verify environment variable configuration
verify_env_vars

# Log deployment mode configuration
log_deployment_mode

# Display system information
display_info

# Wait for services to be ready
wait_for_database
wait_for_services

# Set proper permissions
set_permissions

# Clear Symfony cache
clear_symfony_cache

# ==============================================================================
# Deployment Logic - Shopware is PRE-INSTALLED in the Docker image
# ==============================================================================

log_info "Shopware is pre-installed in the image. Running deployment checks..."

# Verify Shopware installation
if ! is_shopware_installed; then
    log_error "Shopware installation not found! Docker image may be corrupted."
    log_error "Please rebuild the Docker image: docker compose build --no-cache"
    exit 1
fi

# Verify deployment-helper is available
if [ ! -f "vendor/bin/shopware-deployment-helper" ]; then
    log_error "Deployment-helper not found! Docker image may be corrupted."
    log_error "Please rebuild the Docker image: docker compose build --no-cache"
    exit 1
fi

# Run deployment-helper for:
# - Database installation/updates
# - Plugin installation/updates
# - Theme compilation and cache management
log_info "Running deployment-helper for database setup & plugin management..."

if [ "$SKIP_DEPLOYMENT" = "true" ]; then
    log_warn "Skipping deployment (SKIP_DEPLOYMENT=true)"
else
    if vendor/bin/shopware-deployment-helper run --no-interaction; then
        log_info "✓ Deployment completed successfully!"
    else
        log_error "Deployment-helper failed!"
        log_warn "Check the logs above for details"
        exit 1
    fi
fi

# ==============================================================================
# Post-Deployment Operations
# ==============================================================================

# Run system check (exits on failure)
# Note: This is separate from deployment-helper because it affects container startup
run_system_check

# ==============================================================================
# Container Mode Execution
# ==============================================================================

log_info "Determining container mode: ${CONTAINER_MODE:-app}"

case "${CONTAINER_MODE}" in
    worker)
        log_info "=========================================="
        log_info "WORKER MODE: Starting message consumer"
        log_info "=========================================="
        start_worker
        ;;
    
    tasker)
        log_info "=========================================="
        log_info "TASKER MODE: Starting scheduled task runner"
        log_info "=========================================="
        start_tasker
        ;;
    
    app|*)
        log_info "=========================================="
        log_info "APP MODE: Starting FrankenPHP"
        log_info "=========================================="
        
        # Start background worker if enabled
        if [ "${ENABLE_BACKGROUND_WORKER}" = "true" ]; then
            log_info "Starting background worker process..."
            start_worker &
            WORKER_PID=$!
            log_info "Background worker started with PID: $WORKER_PID"
        fi
        
        # Start background tasker if enabled
        if [ "${ENABLE_BACKGROUND_TASKER}" = "true" ]; then
            log_info "Starting background tasker process..."
            start_tasker &
            TASKER_PID=$!
            log_info "Background tasker started with PID: $TASKER_PID"
        fi
        
        echo ""
        log_info "Starting FrankenPHP in worker mode..."
        echo "=================================================="
        echo ""
        
        # Execute FrankenPHP with proper signal handling (as www-data)
        exec gosu www-data "$@" &
        MAIN_PID=$!
        
        # Wait for main process
        wait $MAIN_PID
        EXIT_CODE=$?
        
        # Trigger graceful shutdown
        graceful_shutdown
        ;;
esac

# ==============================================================================
#   - FrankenPHP Caddy server
#   - Supervisor for worker processes
# ==============================================================================
log_info "Starting Supervisor..."
exec gosu www-data /usr/bin/supervisord -c /etc/supervisor/supervisord.conf
