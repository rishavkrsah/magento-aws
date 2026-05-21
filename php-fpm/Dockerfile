# ─────────────────────────────────────────────────────────────
#  Stage 1: Composer dependency installation
#  Uses the full PHP image with all build tools available.
# ─────────────────────────────────────────────────────────────
FROM php:8.2.20-fpm-bookworm AS composer-stage

# Install system packages needed to compile PHP extensions
RUN apt-get update && apt-get install -y --no-install-recommends \
    git \
    unzip \
    libicu-dev \
    libzip-dev \
    libpng-dev \
    libjpeg62-turbo-dev \
    libfreetype6-dev \
    libxml2-dev \
    libxslt-dev \
    libonig-dev \
    libsodium-dev \
    && docker-php-ext-configure gd \
        --with-freetype \
        --with-jpeg \
    && docker-php-ext-install -j$(nproc) \
        bcmath \
        gd \
        intl \
        mbstring \
        pdo_mysql \
        soap \
        xsl \
        zip \
        sockets \
        sodium \
    && pecl install redis \
    && docker-php-ext-enable redis \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# Install Composer 2
COPY --from=composer:2.7 /usr/bin/composer /usr/bin/composer

# ─────────────────────────────────────────────────────────────
#  Stage 2: Runtime image
#  Smaller — only what PHP-FPM needs at runtime.
# ─────────────────────────────────────────────────────────────
FROM php:8.2.20-fpm-bookworm AS runtime

# Runtime-only system libs (no compilers)
RUN apt-get update && apt-get install -y --no-install-recommends \
    libicu72 \
    libzip4 \
    libpng16-16 \
    libjpeg62-turbo \
    libfreetype6 \
    libxml2 \
    libxslt1.1 \
    libonig5 \
    libsodium23 \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# Copy compiled PHP extensions from stage 1
COPY --from=composer-stage /usr/local/lib/php/extensions /usr/local/lib/php/extensions
COPY --from=composer-stage /usr/local/etc/php/conf.d    /usr/local/etc/php/conf.d

# ── Create host-matching user / group ─────────────────────────
# UID 1001 / GID 1001 must match the host user test-ssh / group clp.
# Adjust if your host IDs differ (run `id test-ssh` on the host).
RUN groupadd -g 1001 clp \
    && useradd  -u 1001 -g clp -s /bin/bash -m test-ssh

# ── Application directory ────────────────────────────────────
RUN mkdir -p /var/www/html \
    && chown -R test-ssh:clp /var/www/html

# Copy Composer binary from stage 1
COPY --from=composer-stage /usr/bin/composer /usr/bin/composer

WORKDIR /var/www/html

USER test-ssh

EXPOSE 9000

CMD ["php-fpm", "--nodaemonize"]
