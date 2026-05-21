# Magento 2 on AWS — Dockerised Stack

## Architecture

```
Internet
    │
    ▼ :443 / :80
┌─────────────┐
│   NGINX     │  TLS termination, HTTP→HTTPS redirect,
│  (test-ssh) │  phpMyAdmin reverse proxy
└──────┬──────┘
       │ HTTP :6081
       ▼
┌─────────────┐
│   Varnish   │  Full-page cache (HIT/MISS)
│    7.5.x    │  Cache invalidation via BAN/PURGE
└──────┬──────┘
       │ HTTP :8080 (miss only)
       ▼
┌─────────────┐     ┌──────────┐     ┌──────────────────┐
│  PHP-FPM    │────▶│  MySQL   │     │  Elasticsearch   │
│  Magento    │     │   8.0    │     │     7.17.x       │
│  (test-ssh) │────▶│  128MB   │     │    heap 128MB    │
└──────┬──────┘     └──────────┘     └──────────────────┘
       │
       ▼
┌─────────────┐
│    Redis    │  DB 0 = default cache
│    8.0.x    │  DB 1 = full-page cache
│             │  DB 2 = sessions
└─────────────┘

┌─────────────┐     ┌──────────┐
│    Cron     │     │phpMyAdmin│
│  (sidecar)  │     │ /pma/    │
└─────────────┘     └──────────┘
```

All containers share the `magento_net` Docker bridge network.  
Only NGINX is exposed on the host (ports 80 + 443).

---

## AWS Details

| Field | Value |
|-------|-------|
| Region | us-east-1 (change to Free Tier eligible region) |
| Instance type | t3.micro (1 vCPU, 1 GB RAM) |
| AMI | Debian 12 (Bookworm) — `ami-0b6e18d7709a0f936` (us-east-1) |
| Storage | 30 GB gp3 EBS (Free Tier max) |
| Elastic IP | Attached while running — 1 EIP free |

### Security Group Rules

| Port | Protocol | Source | Reason |
|------|----------|--------|--------|
| 22 | TCP | Your IP only | SSH admin access |
| 80 | TCP | 0.0.0.0/0 | HTTP → HTTPS redirect |
| 443 | TCP | 0.0.0.0/0 | HTTPS (Magento + phpMyAdmin) |

All other ports (3306, 6379, 9200, 6081) are **not** exposed publicly.

### `/etc/hosts` line for reviewers
```
<YOUR_ELASTIC_IP>  test.dyna.com
```

---

## Prerequisites

- Fresh Debian 12 EC2 instance
- SSH access as `ubuntu` or `admin` (key-based)
- `git` installed (`sudo apt-get install git`)
- Magento Marketplace API keys (free — see below)

### Get Magento Marketplace keys (free)
1. Go to https://marketplace.magento.com and create a free account
2. In your account → Access Keys → Create a new key pair
3. **Public key** = Composer username
4. **Private key** = Composer password

---

## Quick Start (2 commands)

```bash
# 1. On your EC2 instance — run as root
sudo bash provisioning/provision.sh

# 2. Switch to test-ssh user
sudo su - test-ssh
cd magento-aws

# 3. Copy and fill in your secrets
cp .env.example .env
nano .env          # change all passwords + add Magento Marketplace keys

# 4. Install everything (takes ~10 minutes)
make install
```

---

## Step-by-Step (if you prefer manual)

### Step 1 — Launch EC2 instance
1. AWS Console → EC2 → Launch Instance
2. Name: `magento-devops`
3. AMI: Search "Debian 12" → select official Debian image
4. Instance type: `t3.micro`
5. Key pair: create new → download `.pem` file
6. Security group: allow ports 22, 80, 443
7. Storage: 30 GB gp3
8. Launch

### Step 2 — Assign Elastic IP
1. EC2 → Elastic IPs → Allocate
2. Actions → Associate → select your instance
3. Note the IP address

### Step 3 — SSH into instance
```bash
# On your Linux machine
chmod 400 your-key.pem
ssh -i your-key.pem admin@YOUR_ELASTIC_IP
```

### Step 4 — Run provisioning script
```bash
# Clone repo first
git clone https://github.com/YOUR_USERNAME/magento-aws.git
cd magento-aws
sudo bash provisioning/provision.sh
```

### Step 5 — Generate TLS certificate
```bash
# Already done by `make certs` or `make install`, but here's the manual command:
openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
    -keyout nginx/certs/test.dyna.com.key \
    -out    nginx/certs/test.dyna.com.crt \
    -subj "/C=US/ST=State/L=City/O=Org/CN=test.dyna.com" \
    -addext "subjectAltName=DNS:test.dyna.com"
```

### Step 6 — Start stack
```bash
make install   # first time (installs Magento)
# or
make up        # subsequent starts
```

---

## Accessing the Stack

| Service | URL | Credentials |
|---------|-----|-------------|
| Storefront | https://test.dyna.com/ | — |
| Admin | https://test.dyna.com/manage_store/ | Sent out-of-band |
| phpMyAdmin | https://test.dyna.com/pma/ | HTTP auth then MySQL auth |

---

## Design Decisions

### Why t3.micro over t2.micro?
t3.micro is Free Tier eligible in most regions (check yours) and provides burstable CPU credits, which helps during Magento's heavy indexing operations.

### Memory tuning rationale (1 GB total)
| Service | Limit | Why |
|---------|-------|-----|
| MySQL | 256 MB | InnoDB buffer pool at 128 MB; connections capped at 50 |
| Elasticsearch | 300 MB | Heap set to 128 MB via ES_JAVA_OPTS; ES needs headroom |
| PHP-FPM | 384 MB | max_children=2; each worker ~80–100 MB under Magento |
| Redis | 80 MB | maxmemory 64 MB; evicts LRU keys when full |
| Varnish | 80 MB | 64 MB cache; rest for VCL/admin |
| NGINX | 64 MB | Static file serving, minimal workers |
| **Total** | **~1164 MB** | Swap (2 GB) handles overflow |

### Why a 2 GB swapfile?
Elasticsearch and Magento's Composer install peak above 1 GB. Swap prevents OOM kills at the cost of slower performance during spikes, which is acceptable for a demo/assessment environment.

### Multi-stage PHP-FPM Dockerfile
Stage 1 installs build tools + compiles extensions. Stage 2 is runtime-only — no compilers, no dev headers. This keeps the final image lean and reduces attack surface.

### Redis logical databases
- DB 0: default cache (config, blocks, layouts)
- DB 1: full-page cache (rendered HTML pages)
- DB 2: sessions (customer login state)

This separation allows each cache type to be flushed independently without affecting the others.

### Varnish placement
NGINX terminates TLS (Varnish cannot handle HTTPS natively). NGINX proxies to Varnish on port 6081. Varnish serves cached HTML; cache misses go to php-fpm. This is the standard Magento 2 architecture.

### Non-root containers
All application containers run as UID 1001 (`test-ssh`) / GID 1001 (`clp`), matching the host user. This ensures volume-mounted files have consistent ownership and prevents privilege escalation if a container is compromised.

### Secrets management
All credentials are in `.env` (gitignored). `.env.example` contains placeholder values for documentation. No secrets appear in Dockerfiles or docker-compose.yml images.

---

## Redis verification
```bash
# Check keys exist in all 3 logical databases
docker compose exec redis redis-cli -n 0 DBSIZE   # default cache
docker compose exec redis redis-cli -n 1 DBSIZE   # page cache
docker compose exec redis redis-cli -n 2 DBSIZE   # sessions
```

## Varnish HIT/MISS verification
```bash
# First request = MISS (not yet cached)
curl -sk -I https://test.dyna.com/ | grep X-Magento-Cache-Debug

# Second request = HIT (served from Varnish cache)
curl -sk -I https://test.dyna.com/ | grep X-Magento-Cache-Debug
```

## Acceptance test commands
```bash
# 1. HTTP → HTTPS redirect
curl -I http://test.dyna.com/

# 2. Container user check
docker compose exec php-fpm whoami
docker compose exec php-fpm id

# 3. Data persistence test
docker compose down && docker compose up -d
# Wait 60s, then verify storefront still loads

# 4. Cron running
docker compose logs cron | tail -20
```

---

## app/etc/env.php Redis fragment (secrets redacted)
```php
'cache' => [
    'frontend' => [
        'default' => [
            'backend' => 'Magento\\Framework\\Cache\\Backend\\Redis',
            'backend_options' => [
                'server' => 'redis',
                'port'   => '6379',
                'database' => '0',
            ],
        ],
        'page_cache' => [
            'backend' => 'Magento\\Framework\\Cache\\Backend\\Redis',
            'backend_options' => [
                'server' => 'redis',
                'port'   => '6379',
                'database' => '1',
            ],
        ],
    ],
],
'session' => [
    'save' => 'redis',
    'redis' => [
        'host'     => 'redis',
        'port'     => '6379',
        'database' => '2',
    ],
],
```

---

## Permissions model
```
Directories: 750  (rwxr-x---)  owned by test-ssh:clp
Files:       640  (rw-r-----)  owned by test-ssh:clp
Writable:    var/  pub/static/  pub/media/  generated/
```
These are re-applied on every `make install` and survive container rebuilds because they are set on the **volume data**, not the image layer.

---

## Known Limitations
- Self-signed TLS certificate will show browser warnings — expected for this assessment
- On t2/t3.micro, Magento install takes 10–15 minutes due to CPU credits and RAM constraints
- Elasticsearch 7.17 is near end-of-life; production should use OpenSearch 2.x
- phpMyAdmin IP allow-listing is not implemented (HTTP basic auth only) — would add `allow <IP>; deny all;` in NGINX for production

---

## Teardown (after interview)
```bash
# Stop containers
docker compose down -v   # -v removes volumes

# On AWS console:
# 1. Terminate EC2 instance
# 2. Release Elastic IP
# 3. Delete Security Group
# 4. Delete key pair (optional)
```
