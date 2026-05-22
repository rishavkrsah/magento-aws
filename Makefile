# ─────────────────────────────────────────────────────────────
#  Makefile — Magento 2 on AWS / Docker stack
#  Usage:  make install      (first-time setup)
#          make up           (start stack)
#          make down         (stop stack)
#          make logs         (tail all logs)
#          make shell        (shell into php-fpm container)
#          make reindex      (run Magento reindex)
# ─────────────────────────────────────────────────────────────

.PHONY: install up down logs shell reindex certs

# ── Generate TLS certificate ─────────────────────────────────
certs:
	@echo "==> Generating self-signed TLS cert for test.dyna.com"
	mkdir -p nginx/certs
	openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
	    -keyout nginx/certs/test.dyna.com.key \
	    -out    nginx/certs/test.dyna.com.crt \
	    -subj "/C=US/ST=State/L=City/O=Org/CN=test.dyna.com" \
	    -addext "subjectAltName=DNS:test.dyna.com"
	@echo "✅  Cert written to nginx/certs/"

# ── Generate phpMyAdmin basic-auth password file ─────────────
htpasswd:
	@echo "==> Creating phpMyAdmin .htpasswd"
	@if ! command -v htpasswd > /dev/null 2>&1; then \
	    apt-get install -y apache2-utils; \
	fi
	htpasswd -cb nginx/conf.d/.htpasswd \
	    "$$(grep PMA_AUTH_USER .env | cut -d= -f2)" \
	    "$$(grep PMA_AUTH_PASS .env | cut -d= -f2)"
	@echo "✅  .htpasswd written to nginx/conf.d/"

# ── First-time full install ───────────────────────────────────
install: certs htpasswd
	@echo "==> Building images"
	docker compose build --no-cache

	@echo "==> Starting infrastructure (MySQL, Redis, ES)"
	docker compose up -d mysql redis elasticsearch

	@echo "==> Waiting 30s for MySQL and ES to be healthy"
	sleep 30

	@echo "==> Installing Magento via Composer (takes 5-10 min)"
	docker compose run --rm php-fpm bash -c "\
	    composer create-project \
        --repository-url=https://repo.magento.com/ \
        magento/project-community-edition=2.4.7 \
        /tmp/magento_install \
    && cp -a /tmp/magento_install/. /var/www/html/ \
	    && php bin/magento setup:install \
	        --base-url=\$${MAGENTO_BASE_URL} \
	        --base-url-secure=\$${MAGENTO_BASE_URL_SECURE} \
	        --db-host=mysql \
	        --db-name=\$${MYSQL_DATABASE} \
	        --db-user=\$${MYSQL_USER} \
	        --db-password=\$${MYSQL_PASSWORD} \
	        --admin-firstname=\$${MAGENTO_ADMIN_FIRSTNAME} \
	        --admin-lastname=\$${MAGENTO_ADMIN_LASTNAME} \
	        --admin-email=\$${MAGENTO_ADMIN_EMAIL} \
	        --admin-user=\$${MAGENTO_ADMIN_USER} \
	        --admin-password=\$${MAGENTO_ADMIN_PASSWORD} \
	        --admin-use-security-key=1 \
	        --backend-frontname=\$${MAGENTO_ADMIN_URI} \
	        --language=en_US \
	        --currency=USD \
	        --timezone=America/Chicago \
	        --use-rewrites=1 \
	        --use-secure=1 \
	        --use-secure-admin=1 \
	        --session-save=redis \
	        --session-save-redis-host=redis \
	        --session-save-redis-port=6379 \
	        --session-save-redis-db=2 \
	        --cache-backend=redis \
	        --cache-backend-redis-server=redis \
	        --cache-backend-redis-db=0 \
	        --page-cache=redis \
	        --page-cache-redis-server=redis \
	        --page-cache-redis-db=1 \
	        --search-engine=elasticsearch7 \
	        --elasticsearch-host=elasticsearch \
	        --elasticsearch-port=9200 \
	    && php bin/magento sampledata:deploy \
	    && php bin/magento setup:upgrade \
	    && php bin/magento indexer:reindex \
	    && php bin/magento cache:flush \
	"

	@echo "==> Fixing permissions"
	docker compose run --rm php-fpm bash -c "\
	    find /var/www/html -type d -exec chmod 750 {} \; && \
	    find /var/www/html -type f -exec chmod 640 {} \; && \
	    chmod +x /var/www/html/bin/magento \
	"

	@echo "==> Bringing up full stack"
	docker compose up -d

	@echo ""
	@echo "✅  Stack is up!"
	@echo "   Storefront:  https://test.dyna.com/"
	@echo "   Admin:       https://test.dyna.com/\$$(grep MAGENTO_ADMIN_URI .env | cut -d= -f2)/"
	@echo "   phpMyAdmin:  https://test.dyna.com/pma/"

# ── Day-to-day commands ───────────────────────────────────────
up:
	docker compose up -d

down:
	docker compose down

logs:
	docker compose logs -f

shell:
	docker compose exec php-fpm bash

reindex:
	docker compose exec php-fpm php bin/magento indexer:reindex
