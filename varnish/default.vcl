# ─────────────────────────────────────────────────────────────
#  Varnish VCL for Magento 2
#  Generated from Magento Admin → Stores → Config →
#  Advanced → System → Full Page Cache, then customised.
#
#  Backend: php-fpm container on port 9000
#  (NGINX inside the container handles fastcgi; Varnish talks HTTP)
# ─────────────────────────────────────────────────────────────

vcl 4.1;

import std;

# ── Backend: NGINX inside php-fpm container ──────────────────
# Varnish receives HTTP from NGINX (port 443 → 6081),
# and forwards cache-misses to the php-fpm NGINX listener.
backend default {
    .host = "php-fpm";
    .port = "8080";          # internal NGINX port (HTTP, no TLS needed inside Docker net)
    .first_byte_timeout     = 600s;
    .connect_timeout        = 5s;
    .between_bytes_timeout  = 600s;
}

# ── Magento 2 cache invalidation ACL ────────────────────────
acl purge {
    "localhost";
    "php-fpm";
    "nginx";
    "127.0.0.1";
}

# ─────────────────────────────────────────────────────────────
#  vcl_recv  — decide what to do with incoming requests
# ─────────────────────────────────────────────────────────────
sub vcl_recv {

    # Strip port from Host header
    set req.http.Host = regsub(req.http.Host, ":[0-9]+", "");

    # Magento PURGE support
    if (req.method == "PURGE") {
        if (!client.ip ~ purge) {
            return (synth(405, "Method not allowed"));
        }
        return (purge);
    }

    # Magento BAN support (cache tag invalidation)
    if (req.method == "BAN") {
        if (!client.ip ~ purge) {
            return (synth(405, "Method not allowed"));
        }
        ban("obj.http.X-Magento-Tags ~ " + req.http.X-Magento-Tags-Pattern);
        return (synth(200, "Banned"));
    }

    # Only cache GET and HEAD
    if (req.method != "GET" && req.method != "HEAD") {
        return (pass);
    }

    # Do not cache admin area or API
    if (req.url ~ "^/(index.php/)?(admin|rest|soap|graphql|paypal)") {
        return (pass);
    }

    # Do not cache if customer is logged in
    if (req.http.cookie ~ "PHPSESSID" || req.http.cookie ~ "mage-cache-sessid") {
        return (pass);
    }

    # Strip non-essential cookies so Varnish can cache the response
    set req.http.cookie = regsuball(req.http.cookie, "has_js=[^;]+(; )?", "");
    set req.http.cookie = regsuball(req.http.cookie, "(?i)^[^=]+=\s*$[;]?", "");

    if (req.http.cookie ~ "^\s*$") {
        unset req.http.cookie;
    }

    # Pass through health check
    if (req.url == "/health_check.php") {
        return (pass);
    }

    return (hash);
}

# ─────────────────────────────────────────────────────────────
#  vcl_hash  — what makes a unique cache entry
# ─────────────────────────────────────────────────────────────
sub vcl_hash {
    hash_data(req.url);

    if (req.http.Host) {
        hash_data(req.http.Host);
    } else {
        hash_data(server.ip);
    }

    # Separate cache for HTTPS
    if (req.http.X-Forwarded-Proto) {
        hash_data(req.http.X-Forwarded-Proto);
    }

    return (lookup);
}

# ─────────────────────────────────────────────────────────────
#  vcl_backend_response  — what to do with the backend reply
# ─────────────────────────────────────────────────────────────
sub vcl_backend_response {

    # Cache TTL from backend header, default 1 hour
    if (beresp.ttl <= 0s || beresp.http.Set-Cookie) {
        set beresp.ttl   = 120s;
        set beresp.grace = 300s;
        return (deliver);
    }

    set beresp.grace = 300s;

    return (deliver);
}

# ─────────────────────────────────────────────────────────────
#  vcl_deliver  — add debug headers so reviewers can verify HIT/MISS
# ─────────────────────────────────────────────────────────────
sub vcl_deliver {

    # X-Magento-Cache-Debug header visible to curl / browser devtools
    if (obj.hits > 0) {
        set resp.http.X-Magento-Cache-Debug = "HIT";
    } else {
        set resp.http.X-Magento-Cache-Debug = "MISS";
    }

    set resp.http.X-Cache-Hits = obj.hits;

    # Remove internal Magento tagging headers from public responses
    unset resp.http.X-Magento-Tags;

    return (deliver);
}
