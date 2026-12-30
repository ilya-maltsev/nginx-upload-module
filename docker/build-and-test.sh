#!/bin/bash
# Build nginx + this module from sources inside the test container, install
# them the way the acceptance config expects, start nginx and run the test
# suite.  Re-runnable: the module is rebuilt from the CURRENT working copy
# every run (the build tree is recreated), while the nginx core is built
# only when missing (NGINX_FORCE_BUILD=1 forces a core rebuild too).
#
#   docker compose up -d --build
#   docker compose exec test bash /src/docker/build-and-test.sh
set -euo pipefail

SRC=${SRC:-/src}
NGINX_VERSION=${NGINX_VERSION:-1.30.9}
CACHE="$SRC/docker/cache"
TARBALL="$CACHE/nginx-$NGINX_VERSION.tar.gz"
B=/tmp/nginx-$NGINX_VERSION

# --- nginx sources ----------------------------------------------------------
if [ ! -f "$TARBALL" ]; then
  mkdir -p "$CACHE"
  # If this curl fails (TLS/network restrictions), seed docker/cache/
  # with the tarball manually (see README).
  curl -fSL --retry 3 -o "$TARBALL.part" \
    "https://nginx.org/download/nginx-$NGINX_VERSION.tar.gz"
  mv "$TARBALL.part" "$TARBALL"
fi
# integrity gate for the cache-seeded path (sha256sum -c if a checksum exists)
if [ -f "$TARBALL.sha256" ]; then
  ( cd "$CACHE" && sha256sum -c "$(basename "$TARBALL").sha256" )
fi

getent group  nginx >/dev/null || groupadd -r nginx
getent passwd nginx >/dev/null || \
  useradd -r -g nginx -s /sbin/nologin -d /var/lib/nginx -c "nginx user" nginx

rm -rf "$B" && mkdir -p "$B"
tar xzf "$TARBALL" -C "$B" --strip-components=1

# One configure-args set is used for BOTH the core and the module so the
# dynamic .so always matches the core's struct layout (NGX_COMPAT + debug).
ARGS=(--prefix=/usr/share/nginx --sbin-path=/usr/sbin/nginx
  --modules-path=/usr/lib64/nginx/modules --conf-path=/etc/nginx/nginx.conf
  --error-log-path=/var/log/nginx/error.log --http-log-path=/var/log/nginx/access.log
  --pid-path=/run/nginx.pid --lock-path=/run/lock/subsys/nginx
  --http-client-body-temp-path=/var/lib/nginx/tmp/client_body
  --http-proxy-temp-path=/var/lib/nginx/tmp/proxy
  --user=nginx --group=nginx
  --with-compat --with-debug --with-file-aio --with-threads
  --with-http_ssl_module --with-http_v2_module --with-http_v3_module
  --with-http_realip_module --with-http_gzip_static_module
  --with-pcre --with-pcre-jit)

cd "$B"

# --- nginx core -------------------------------------------------------------
if ! command -v nginx >/dev/null 2>&1 || [ "${NGINX_FORCE_BUILD:-0}" = 1 ]; then
  ./configure "${ARGS[@]}"
  make -j"$(nproc)"
  make install
fi

mkdir -p /var/lib/nginx/tmp /var/log/nginx /var/upload \
         /etc/nginx/modules /usr/lib64/nginx/modules /etc/nginx/conf.d
chown nginx:nginx /var/lib/nginx /var/upload

# --- module as dynamic module (same core, same args) ------------------------
if [ ! -f "$B/objs/ngx_http_upload_module.so" ]; then
  ./configure "${ARGS[@]}" --add-dynamic-module="$SRC"
  make modules
fi
cp -f "$B/objs/ngx_http_upload_module.so" /usr/lib64/nginx/modules/
echo 'load_module /usr/lib64/nginx/modules/ngx_http_upload_module.so;' \
  > /etc/nginx/modules/ngx_http_upload_module.conf

# --- deploy the acceptance configuration (top-level modules include!) ------
cp -f "$SRC/tests/nginx.conf" /etc/nginx/nginx.conf
cp -f "$SRC"/tests/conf.d/*.conf /etc/nginx/conf.d/
nginx -t

# NOTE: a module .so swap needs a full restart - "nginx -s reload" does not
# re-dlopen.
nginx -s stop 2>/dev/null || true
sleep 0.5
nginx

exec bash "$SRC/tests/run-tests.sh"
