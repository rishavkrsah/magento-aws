#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
#  provision.sh
#  Run once on a fresh Debian 12 (Bookworm) EC2 instance as root.
#  Sets up: swap, users, Docker, firewall, project directory.
#
#  Usage:
#    chmod +x provision.sh
#    sudo ./provision.sh
# ─────────────────────────────────────────────────────────────
set -euo pipefail

echo "==> [1/7] Updating packages"
apt-get update -qq
apt-get upgrade -y -qq

echo "==> [2/7] Creating swap (2 GB)"
# 2 GB swap is essential — Magento + ES will exceed 1 GB RAM
if [ ! -f /swapfile ]; then
    fallocate -l 2G /swapfile
    chmod 600 /swapfile
    mkswap /swapfile
    swapon /swapfile
    echo '/swapfile none swap sw 0 0' >> /etc/fstab
    # Tune swappiness: only use swap when RAM is almost full
    echo 'vm.swappiness=10'           >> /etc/sysctl.conf
    echo 'vm.vfs_cache_pressure=50'   >> /etc/sysctl.conf
    sysctl -p
fi

echo "==> [3/7] Creating user test-ssh (UID 1001) and group clp (GID 1001)"
if ! getent group clp > /dev/null 2>&1; then
    groupadd -g 1001 clp
fi
if ! id test-ssh > /dev/null 2>&1; then
    useradd -m -u 1001 -g clp -s /bin/bash test-ssh
    # Add to docker group (created below)
fi

echo "==> [4/7] Installing Docker Engine"
apt-get install -y -qq ca-certificates curl gnupg lsb-release
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/debian/gpg \
    | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
chmod a+r /etc/apt/keyrings/docker.gpg

echo \
  "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] \
  https://download.docker.com/linux/debian \
  $(lsb_release -cs) stable" \
  > /etc/apt/sources.list.d/docker.list

apt-get update -qq
apt-get install -y -qq docker-ce docker-ce-cli containerd.io \
    docker-buildx-plugin docker-compose-plugin

# Add test-ssh to docker group so it can run docker without sudo
usermod -aG docker test-ssh

systemctl enable --now docker

echo "==> [5/7] Firewall (ufw)"
apt-get install -y -qq ufw
ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp    comment "SSH"
ufw allow 80/tcp    comment "HTTP  (redirect to HTTPS)"
ufw allow 443/tcp   comment "HTTPS Magento + phpMyAdmin"
# Do NOT expose 3306 (MySQL), 6379 (Redis), 9200 (ES), 6081 (Varnish)
ufw --force enable

echo "==> [6/7] Hardening SSH (disable password auth)"
sed -i 's/^#*PasswordAuthentication.*/PasswordAuthentication no/' /etc/ssh/sshd_config
sed -i 's/^#*PermitRootLogin.*/PermitRootLogin no/'               /etc/ssh/sshd_config
systemctl reload sshd

echo "==> [7/7] Cloning project and setting ownership"
PROJECT_DIR="/home/test-ssh/magento-aws"
if [ ! -d "$PROJECT_DIR" ]; then
    # Replace with your own GitHub repo URL after you push
    git clone https://github.com/YOUR_USERNAME/magento-aws.git "$PROJECT_DIR"
fi
chown -R test-ssh:clp "$PROJECT_DIR"

echo ""
echo "✅  Provisioning complete."
echo "   Next steps (run as test-ssh):"
echo "   1. cd $PROJECT_DIR"
echo "   2. cp .env.example .env   # then edit with real passwords"
echo "   3. make install"
echo ""
