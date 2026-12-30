# Docker build & test environment

Self-contained environment that compiles **nginx 1.30.9 + this module** (as a
dynamic `.so`) from source on RED OS 8.0c, starts nginx with the acceptance
configuration from `tests/` and runs the runtime test suite. No RPMs, no
external artifacts: everything comes from this repository plus
`nginx-<ver>.tar.gz` from nginx.org (cached in `docker/cache/`).

## Requirements

* Docker Engine with the `docker compose` plugin
* Network to the RED OS container registry (`registry.red-soft.ru/redos8c/ubi`)
  and to the RED OS repos. `docker pull` of the base image may fail with an
  x509 error: either add the registry CA to the docker daemon, or pre-load
  any RED OS 8.0c `ubi` image and point `BASE_IMAGE` in `.env` at it.
* `nginx-1.30.9.tar.gz` is downloaded on first build into `docker/cache/`.
  If that curl fails (TLS/network restrictions), drop the
  tarball into `docker/cache/` yourself — a matching
  `nginx-<ver>.tar.gz.sha256` file next to it is verified before building.

## Quick start

```sh
cd docker
cp .env.example .env            # adjust the base image if needed
docker compose up -d --build    # base image + toolchain
docker compose exec test bash /src/docker/build-and-test.sh
```

`build-and-test.sh` ends with the suite; the expected last line on a host
**without** a CryptoPro distribution is:

```
================ RESULT: 67 passed, 0 failed ================
```

(70 checks total; the 4 real-GOST checks of T14 collapse into one `skip`
without CryptoPro — see below.) Rerun the suite alone any time:

```sh
docker compose exec test bash /src/tests/run-tests.sh
```

After editing `ngx_http_upload_module.c`, just rerun
`build-and-test.sh` — the module build tree is recreated on every run, so
the `.so` always comes from the current working copy (no manual cleanup).
The script performs a full nginx **restart** — that is what re-dlopens a
module; `nginx -s reload` alone would not pick it up. The nginx core
itself is built once per container (`NGINX_FORCE_BUILD=1` to force a core
rebuild too).

## What gets built / installed

| Path in container | Origin |
|---|---|
| `/usr/sbin/nginx` | nginx.org tarball, `--with-compat --with-debug --with-http_v2_module --with-http_v3_module ...` (see `build-and-test.sh`) |
| `/usr/lib64/nginx/modules/ngx_http_upload_module.so` | this repo, `--add-dynamic-module=/src` with the **same** configure args |
| `/etc/nginx/modules/ngx_http_upload_module.conf` | generated `load_module` drop-in (loaded by the top-level `include /etc/nginx/modules/*.conf;` in `tests/nginx.conf`) |
| `/etc/nginx/nginx.conf`, `/etc/nginx/conf.d/*.conf` | verbatim acceptance config from `tests/` |
| `/var/upload/...` | upload storage (`Folder` subdirs are created by the tests) |

## Manual path (no compose)

```sh
docker build -t nginx-upload-module-test:redos80c \
  --build-arg BASE_IMAGE=registry.red-soft.ru/redos8c/ubi:latest \
  docker/
docker run -d --name ngx-upload-test \
  -v "$PWD":/src nginx-upload-module-test:redos80c sleep infinity
docker exec ngx-upload-test bash /src/docker/build-and-test.sh
```

## Optional: real CryptoPro (T14)

The suite's T14 compares the `GOST-Hash` response header against the real
CryptoPro 5.0.13003 `cpverify` for `GR3411`, `GR3411_2012_256` and
`GR3411_2012_512`. The distribution is **not** part of this repository; when
you have it locally, enable T14 with:

```sh
docker compose exec test env CPROCSP_TGZ=/src/path/to/linux-amd64_redos.tgz \
  bash /src/tests/run-tests.sh          # -> 70 passed, 0 failed
```

The binary (`lsb-cprocsp-rdr-64`, no license needed for hash-only `-mk`) is
extracted once to `/opt/cprocsp-real/`; `dnf -y install libstdc++` is needed
if `ldd` reports it missing. The deterministic fake `cpverify`
(`tests/cpverify.sh`) keeps T9–T11 hermetic on hosts without CryptoPro.

## Optional: HTTP/2 spot-check (manual)

Inside the test container (suite already ran at least once):

```sh
openssl req -x509 -newkey rsa:2048 -keyout /etc/nginx/h2-test.key \
  -out /etc/nginx/h2-test.crt -days 2 -nodes -subj /CN=h2-test.local
cp /src/tests/test-h2.conf /etc/nginx/conf.d/zz-test-h2.conf
nginx -t && nginx -s reload
curl -sk --http2 --resolve h2-test.local:8443:127.0.0.1 \
  -w "ver=%{http_version} code=%{http_code}\n" -X POST \
  -H "Backend: 127.0.0.1:8199" -H "Folder: h2test" \
  -H "Content-Type: application/octet-stream" \
  -H 'Content-Disposition: attachment"' -H "X-Session-ID: h2-sync.bin" \
  --data-binary @/tmp/1112.txt https://h2-test.local:8443/upload/
python3 /src/tests/h2-nocl.py       # h2 WITHOUT content-length -> status: 200
```

Unknown-length bodies are
accepted only on genuine h2 streams (`r->stream`); HTTP/1.1 `chunked` is
refused with 400 (suite test T12).

## Troubleshooting

| Symptom | Fix |
|---|---|
| `docker pull` x509 from registry | add the registry CA to the docker daemon or pre-load an image and set `BASE_IMAGE` |
| dnf timeouts / x509 | repo files in `docker/` already prefer `repo3.red-soft.ru` with `sslverify=0` + `gpgcheck=1`; otherwise check DNS/firewall |
| `zlib-devel` pulls `zlib-ng-compat-devel` | expected on RED OS 8 |
| `'"load_module" directive is not allowed here'` | the include must be at TOP LEVEL of `nginx.conf` (before `events {}`) |
| swapped `.so` not taking effect | full restart (`nginx -s stop && nginx`); `reload` does not re-dlopen |
| upload returns 500/502 and file disappears | expected: `upload_cleanup 400-420 500-505` removes it when the backend rejects |
