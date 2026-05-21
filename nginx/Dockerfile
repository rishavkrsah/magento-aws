# Pin to an explicit digest-stable tag — never :latest in production
FROM nginx:1.27.0-bookworm

# Create host-matching user (same UID/GID as on the EC2 host)
RUN groupadd -g 1001 clp \
    && useradd -u 1001 -g clp -s /bin/bash -M test-ssh

# Remove default config
RUN rm /etc/nginx/conf.d/default.conf

# nginx.conf sets the worker user
COPY nginx.conf /etc/nginx/nginx.conf

EXPOSE 80 443

# Run as root to bind 80/443, worker processes drop to test-ssh via nginx.conf
CMD ["nginx", "-g", "daemon off;"]
