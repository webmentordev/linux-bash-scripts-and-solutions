#!/usr/bin/env bash
set -euo pipefail

usage() {
    echo "Usage:" >&2
    echo "  $0 php [static] <domain> <root> [php-version]" >&2
    echo "  $0 simple [static] <domain> <root>" >&2
    echo "  $0 proxy <domain> <ip:port>" >&2
    exit 1
}

[ "$(id -u)" -eq 0 ] || { echo "Run as root" >&2; exit 1; }

type="${1:-}"
[ -n "$type" ] || usage
if [ "${2:-}" = "static" ]; then
    set -- "$type" "${@:3}"
fi

domain="${2:-}"
target="${3:-}"
phpver="${4:-8.3}"

[ -n "$domain" ] && [ -n "$target" ] || usage
[[ "$domain" =~ ^[A-Za-z0-9.-]+$ ]] || { echo "Invalid domain" >&2; exit 1; }

available="/etc/nginx/sites-available/$domain"
enabled="/etc/nginx/sites-enabled/$domain"

render() {
    sed -e "s|@DOMAIN@|$domain|g" \
        -e "s|@TARGET@|$target|g" \
        -e "s|@PHPVER@|$phpver|g"
}

case "$type" in
php)
    [ -d "$target" ] || { echo "Path not found: $target" >&2; exit 1; }
    render > "$available" <<'EOF'
server {
    listen 80;
    listen [::]:80;
    server_name @DOMAIN@;

    root @TARGET@;
    add_header X-Frame-Options "SAMEORIGIN";
    add_header X-XSS-Protection "1; mode=block";
    add_header X-Content-Type-Options "nosniff";
    index index.html index.htm index.php;

    client_max_body_size 120M;
    charset utf-8;

    gzip on;
    gzip_vary on;
    gzip_proxied any;
    gzip_comp_level 6;
    gzip_min_length 256;
    gzip_types text/plain text/css text/xml text/javascript application/javascript application/x-javascript application/json application/xml application/xml+rss application/vnd.ms-fontobject application/x-font-ttf font/opentype image/svg+xml image/x-icon;

    location ^~ /livewire/ {
        try_files $uri $uri/ /index.php?$query_string;
    }

    location ~* ^/build/.*\.(?:js|mjs|css|woff2?|ttf|otf|eot|png|jpg|jpeg|gif|webp|avif|svg|ico)$ {
        try_files $uri =404;
        expires 30d;
        add_header Cache-Control "public, max-age=2592000, immutable";
        access_log off;
    }

    location ~* \.(?:js|mjs|css|png|jpg|jpeg|gif|webp|avif|svg|ico|woff2?|ttf|otf|eot)$ {
        try_files $uri =404;
        expires 30d;
        add_header Cache-Control "public, max-age=2592000, immutable";
        access_log off;
    }

    location / {
        try_files $uri $uri/ /index.php?$query_string;
    }

    location = /favicon.ico { access_log off; log_not_found off; }
    location = /robots.txt  { access_log off; log_not_found off; }

    error_page 404 /index.php;

    location ~ \.php$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:/var/run/php/php@PHPVER@-fpm.sock;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
        include fastcgi_params;
        fastcgi_read_timeout 300;
    }

    location ~ /\.(?!well-known).* {
        deny all;
    }
}
EOF
    ;;
simple)
    [ -d "$target" ] || { echo "Path not found: $target" >&2; exit 1; }
    render > "$available" <<'EOF'
server {
    listen 80;
    listen [::]:80;
    server_name @DOMAIN@;

    root @TARGET@;
    index index.html index.htm;

    add_header X-Frame-Options "SAMEORIGIN";
    add_header X-Content-Type-Options "nosniff";
    charset utf-8;

    gzip on;
    gzip_vary on;
    gzip_proxied any;
    gzip_comp_level 6;
    gzip_min_length 256;
    gzip_types text/plain text/css text/xml text/javascript application/javascript application/json application/xml image/svg+xml;

    location ~* \.(?:js|mjs|css|png|jpg|jpeg|gif|webp|avif|svg|ico|woff2?|ttf|otf|eot)$ {
        try_files $uri =404;
        expires 30d;
        add_header Cache-Control "public, max-age=2592000, immutable";
        access_log off;
    }

    location / {
        try_files $uri $uri/ =404;
    }

    location ~ /\.(?!well-known).* {
        deny all;
    }
}
EOF
    ;;
proxy)
    render > "$available" <<'EOF'
server {
    listen 80;
    listen [::]:80;
    server_name @DOMAIN@;

    location ~* \.(?:css|js|jpg|jpeg|png|gif|ico|svg|webp|avif|woff|woff2|ttf|otf)$ {
        proxy_pass http://@TARGET@;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-Host $server_name;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Real-IP $remote_addr;
        expires 30d;
        add_header Cache-Control "public, immutable";
        access_log off;
    }

    location / {
        proxy_pass http://@TARGET@;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-Host $server_name;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
    }
}
EOF
    ;;
*)
    usage
    ;;
esac

ln -sf "$available" "$enabled"

if nginx -t; then
    systemctl reload nginx
    echo "Enabled $domain"

    certbot_domains="-d $domain"

    echo
    echo "sudo apt install -y certbot python3-certbot-nginx"
    echo "sudo certbot --nginx $certbot_domains"
else
    rm -f "$enabled"
    echo "Config test failed, link removed" >&2
    exit 1
fi