#!/bin/bash
# Runtime acceptance tests for nginx + this upload module.
# Run INSIDE the docker test container (see docker/README.md):
#     bash tests/run-tests.sh
# Assumes: nginx (--with-compat --with-debug) installed, the module .so built
# and loaded via /etc/nginx/modules/*.conf, tests/{nginx.conf,conf.d/*}
# deployed to /etc/nginx, nginx running.  (ubi image has no diffutils: md5sum.)
# Optional: CPROCSP_TGZ=/path/linux-amd64_redos.tgz enables the T14 real-CryptoPro
# checks; without it T14 reports one skip and every other test still runs.
set -u
cd /tmp
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); echo "PASS: $1"; }
bad()  { FAIL=$((FAIL+1)); echo "FAIL: $1"; }

same_file() { [ "$(md5sum < "$1" | cut -d' ' -f1)" = "$(md5sum < "$2" | cut -d' ' -f1)" ]; }
hdr()       { grep -i "^$1:" "$2" | tr -d '\r' | sed "s/^[^:]*: //"; }

HOST=files.domain.com
FOLDER=22205-05-2019
BASE=http://127.0.0.1
P=0123456789abcdef
E64=$P$P$P$P                # 64 hex - expected GOST-Hash for 256-bit modes
E128=$E64$E64               # 128 hex - expected for GR3411_2012_512

# ---------- fixtures -------------------------------------------------------
base64 /dev/urandom | head -c 4096 > /tmp/1112.txt
SIZE=$(stat -c%s /tmp/1112.txt)
CRC=$(python3 -c 'import zlib,sys; print("%08x" % (zlib.crc32(open(sys.argv[1],"rb").read()) & 0xffffffff))' /tmp/1112.txt)

cat > /tmp/backend.py <<'PY'
import http.server
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        n = int(self.headers.get('Content-Length', '0') or 0)
        body = self.rfile.read(n)
        open('/tmp/backend-body.bin', 'wb').write(body)
        open('/tmp/backend-headers.txt', 'w').write(str(self.headers))
        self.send_response(200); self.send_header('Content-Length', '11')
        self.end_headers(); self.wfile.write(b'backend-ok\n')
    def log_message(self, *a): pass
http.server.HTTPServer(('127.0.0.1', 8199), H).serve_forever()
PY
pkill -f /tmp/backend.py 2>/dev/null
nohup python3 /tmp/backend.py >/tmp/backend.log 2>&1 &
sleep 0.5

mkdir -p "/var/upload/$FOLDER" "/var/upload/sh;touch /tmp/pwned"
chown -R nginx:nginx /var/upload
rm -f /tmp/pwned /tmp/cpverify-args.txt /tmp/backend-body.bin

# ---------- T1: curl-example.txt verbatim (/upload -> stub backend) ---------
# Backend 127.0.0.1:81 is the reference stub whose error_page 404=$uri yields
# 404; upload_cleanup 400-420 500-505 must then remove the stored file.
code=$(curl -s -o /tmp/t1.b -w '%{http_code}' -X POST \
  -H "Backend: 127.0.0.1:81" -H "Folder: $FOLDER" -H "Host: $HOST" \
  -H 'Content-Disposition: attachment"' -H "X-Session-ID: 1112.txt" \
  --data-binary @/tmp/1112.txt "$BASE/upload/")
case "$code" in 2*|3*) bad "T1 stub backend should not accept upload (got $code)";; *) ok "T1 stub backend rejected ($code)";; esac
if [ ! -e "/var/upload/$FOLDER/1112.txt" ]; then ok "T1 upload_cleanup removed stored file"; else bad "T1 file left behind (cleanup broken)"; fi

# ---------- T2: /upload-sync self-contained ---------------------------------
code=$(curl -s -D /tmp/t2.h -o /tmp/t2.b -w '%{http_code}' -X POST \
  -H "Folder: $FOLDER" -H "Host: $HOST" \
  -H 'Content-Disposition: attachment"' -H "X-Session-ID: 1112-sync.txt" \
  --data-binary @/tmp/1112.txt "$BASE/upload-sync/")
[ "$code" = 200 ] && ok "T2 status 200" || bad "T2 status (got $code)"
[ "$(hdr Filename /tmp/t2.h)" = "1112-sync.txt" ] && ok "T2 Filename header" || bad "T2 Filename header ($(hdr Filename /tmp/t2.h))"
[ "$(hdr Folder /tmp/t2.h)" = "$FOLDER" ] && ok "T2 Folder header" || bad "T2 Folder header"
[ "$(hdr Storage /tmp/t2.h)" = "s1.files.domain.com" ] && ok "T2 Storage header" || bad "T2 Storage header"
[ "$(hdr CRC32 /tmp/t2.h | tr A-Z a-z)" = "$CRC" ] && ok "T2 CRC32 header ($CRC)" || bad "T2 CRC32 header (got $(hdr CRC32 /tmp/t2.h))"
if same_file /tmp/1112.txt "/var/upload/$FOLDER/1112-sync.txt"; then ok "T2 file stored intact"; else bad "T2 file missing/corrupt"; fi
[ "$(stat -c%a "/var/upload/$FOLDER/1112-sync.txt" 2>/dev/null)" = 600 ] && ok "T2 perms 600 (user:rw)" || bad "T2 perms (got $(stat -c%a /var/upload/$FOLDER/1112-sync.txt 2>/dev/null))"

# ---------- T3: resumable range merge ---------------------------------------
H=$((SIZE / 2))
head -c "$H" /tmp/1112.txt > /tmp/part1
tail -c +"$((H + 1))" /tmp/1112.txt > /tmp/part2
code1=$(curl -s -o /tmp/t3a.b -w '%{http_code}' -X POST \
  -H "Folder: $FOLDER" -H "Host: $HOST" \
  -H 'Content-Disposition: attachment"' -H "X-Session-ID: 1112-range.txt" \
  -H "Content-Range: bytes 0-$((H - 1))/$SIZE" \
  --data-binary @/tmp/part1 "$BASE/upload-sync/")
code2=$(curl -s -o /tmp/t3b.b -w '%{http_code}' -X POST \
  -H "Folder: $FOLDER" -H "Host: $HOST" \
  -H 'Content-Disposition: attachment"' -H "X-Session-ID: 1112-range.txt" \
  -H "Content-Range: bytes ${H}-$((SIZE - 1))/$SIZE" \
  --data-binary @/tmp/part2 "$BASE/upload-sync/")
echo "  T3 statuses=$code1,$code2"
if same_file /tmp/1112.txt "/var/upload/$FOLDER/1112-range.txt"; then ok "T3 ranges merged into complete file"; else bad "T3 merge broken (statuses $code1/$code2)"; fi

# ---------- T4: /upload -> python backend -----------------------------------
code=$(curl -s -o /tmp/t4.b -w '%{http_code}' -X POST \
  -H "Backend: 127.0.0.1:8199" -H "Folder: $FOLDER" -H "Host: $HOST" \
  -H 'Content-Disposition: attachment"' -H "X-Session-ID: 1112.txt" \
  --data-binary @/tmp/1112.txt "$BASE/upload/")
if [ "$code" = 200 ] && grep -q backend-ok /tmp/t4.b; then ok "T4 proxied to backend, 200 backend-ok"; else bad "T4 proxied (code $code, body $(cat /tmp/t4.b 2>/dev/null))"; fi
for f in name crc32 size storage; do
  grep -qa "name=\"$f\"" /tmp/backend-body.bin && ok "T4 forwarded body has field '$f'" || bad "T4 forwarded body lacks '$f'"
done
tr -d '\r' < /tmp/backend-body.bin | grep -qa "^$SIZE$" && ok "T4 size field value == $SIZE" || bad "T4 size field value != $SIZE"
grep -qa "s1.files.domain.com" /tmp/backend-body.bin && ok "T4 storage field value" || bad "T4 storage field value"
if same_file /tmp/1112.txt "/var/upload/$FOLDER/1112.txt"; then ok "T4 file stored intact"; else bad "T4 file missing/corrupt"; fi
[ "$(stat -c%a "/var/upload/$FOLDER/1112.txt" 2>/dev/null)" = 400 ] && ok "T4 perms 400 (user:r)" || bad "T4 perms (got $(stat -c%a /var/upload/$FOLDER/1112.txt 2>/dev/null))"

# ---------- T5: /download round-trip ----------------------------------------
curl -s -H "Host: $HOST" -o /tmp/t5.b "$BASE/download/$FOLDER/1112.txt"
if same_file /tmp/1112.txt /tmp/t5.b; then ok "T5 download serves stored bytes"; else bad "T5 download mismatch"; fi

# ---------- T6: module DELETE -----------------------------------------------
code=$(curl -s -o /tmp/t6.b -w '%{http_code}' -X DELETE \
  -H "Folder: $FOLDER" -H "Filename: 1112.txt" -H "Host: $HOST" "$BASE/upload-sync/")
[ "$code" = 200 ] && ok "T6 DELETE status 200" || bad "T6 DELETE status (got $code)"
if [ ! -e "/var/upload/$FOLDER/1112.txt" ]; then ok "T6 DELETE removed file"; else bad "T6 file still present"; fi

# ---------- T7: negative - Folder traversal ---------------------------------
code=$(curl -s -o /tmp/t7.b -w '%{http_code}' -X POST \
  -H "Folder: ../evil" -H "Host: $HOST" \
  -H 'Content-Disposition: attachment"' -H "X-Session-ID: 1112.txt" \
  --data-binary @/tmp/1112.txt "$BASE/upload-sync/")
[ "$code" = 400 ] && ok "T7 Folder ../evil -> 400" || bad "T7 expected 400 (got $code)"
if [ ! -e /var/evil ]; then ok "T7 no escape written"; else bad "T7 WROTE OUTSIDE /var/upload!"; fi

# ---------- T8: negative - session id traversal ------------------------------
code=$(curl -s -o /tmp/t8.b -w '%{http_code}' -X POST \
  -H "Folder: $FOLDER" -H "Host: $HOST" \
  -H 'Content-Disposition: attachment"' -H 'X-Session-ID: ../escape' \
  --data-binary @/tmp/1112.txt "$BASE/upload-sync/") || code="closed"
echo "  T8 outcome=$code"
# invalid session id must be answered with 400, not a silent close
[ "$code" = 400 ] && ok "T8 invalid session id -> 400" || bad "T8 expected 400 (got $code)"
if [ ! -e "/var/upload/escape" ]; then ok "T8 session ../escape did not traverse"; else bad "T8 WROTE OUTSIDE folder!"; fi

# ---------- T9/T10: gost shim (execv argv safety, hash length) --------------
cp $HERE/test-gost.conf /etc/nginx/conf.d/zz-test-gost.conf
mkdir -p /opt/cprocsp/bin/amd64
install -m 755 $HERE/cpverify.sh /opt/cprocsp/bin/amd64/cpverify
nginx -t >/tmp/t9.nginx-t.log 2>&1 && nginx -s reload && sleep 0.7 || { bad "T9 nginx reload with gost conf failed"; cat /tmp/t9.nginx-t.log; }
code=$(curl -s -D /tmp/t9.h -o /tmp/t9.b -w '%{http_code}' -X POST \
  -H "Folder: $FOLDER" -H "Host: gost-test.local" \
  -H 'Content-Disposition: attachment"' -H "X-Session-ID: 1112-gost.txt" \
  -H "Hash-Mode: GR3411_2012_256" \
  --data-binary @/tmp/1112.txt "http://127.0.0.1:8081/upload-sync/")
[ "$code" = 200 ] && ok "T9 gost upload status 200" || bad "T9 status (got $code)"
[ "$(hdr GOST-Hash /tmp/t9.h)" = "$E64" ] && ok "T9 GOST-Hash == 64 hex (truncated at hash_len)" || bad "T9 GOST-Hash wrong: $(hdr GOST-Hash /tmp/t9.h)"
{ grep -qx -- '-mk' /tmp/cpverify-args.txt && grep -qx -- "/var/upload/$FOLDER/1112-gost.txt" /tmp/cpverify-args.txt; } \
  && ok "T9 cpverify argv: -mk <path>" || { bad "T9 cpverify argv"; cat /tmp/cpverify-args.txt; }
{ grep -qx -- '-alg' /tmp/cpverify-args.txt && grep -qx -- 'GR3411_2012_256' /tmp/cpverify-args.txt; } \
  && ok "T9 cpverify argv: -alg GR3411_2012_256" || bad "T9 cpverify -alg"

code=$(curl -s -D /tmp/t10.h -o /tmp/t10.b -w '%{http_code}' -X POST \
  -H 'Folder: sh;touch /tmp/pwned' -H "Host: gost-test.local" \
  -H 'Content-Disposition: attachment"' -H "X-Session-ID: inj.txt" \
  -H "Hash-Mode: GR3411_2012_512" \
  --data-binary @/tmp/1112.txt "http://127.0.0.1:8081/upload-sync/")
[ "$code" = 200 ] && ok "T10 injection-probe upload 200" || bad "T10 status (got $code)"
[ "$(hdr GOST-Hash /tmp/t10.h)" = "$E128" ] && ok "T10 GOST-Hash == 128 hex for 512 mode" || bad "T10 GOST-Hash wrong: $(hdr GOST-Hash /tmp/t10.h)"
if [ ! -e /tmp/pwned ]; then ok "T10 shell metachars in path NOT executed (execv)"; else bad "T10 COMMAND INJECTION (/tmp/pwned exists)!"; fi
grep -qx -- '/var/upload/sh;touch /tmp/pwned/inj.txt' /tmp/cpverify-args.txt && ok "T10 literal path passed as single argv" || bad "T10 argv mangled: $(tr '\n' '|' < /tmp/cpverify-args.txt)"
if same_file /tmp/1112.txt "/var/upload/sh;touch /tmp/pwned/inj.txt"; then ok "T10 file stored at literal path"; else bad "T10 file not at literal path"; fi

# ---------- T11: gost missing binary -> graceful (no crash, no header) ------
mv /opt/cprocsp/bin/amd64/cpverify /opt/cprocsp/bin/amd64/cpverify.bak
code=$(curl -s -D /tmp/t11.h -o /tmp/t11.b -w '%{http_code}' -X POST \
  -H "Folder: $FOLDER" -H "Host: gost-test.local" \
  -H 'Content-Disposition: attachment"' -H "X-Session-ID: 1112-nobin.txt" \
  -H "Hash-Mode: GR3411" \
  --data-binary @/tmp/1112.txt "http://127.0.0.1:8081/upload-sync/")
[ "$code" = 200 ] && ok "T11 upload succeeds without cpverify binary" || bad "T11 status (got $code)"
if grep -qi '^GOST-Hash:' /tmp/t11.h; then bad "T11 header pushed despite missing binary"; else ok "T11 no GOST-Hash header when binary missing"; fi
grep -q "command can't be executed" /var/log/nginx/error.log && ok "T11 error logged" || echo "  (note: no error.log line matched 'command can't be executed')"
mv /opt/cprocsp/bin/amd64/cpverify.bak /opt/cprocsp/bin/amd64/cpverify

# ---------- T12: unknown-length body refused on HTTP/1.1 --------------------
# The core body reader (unknown-length tolerant) is only used for genuine
# HTTP/2 streams (r->stream != NULL, set only by the h2 module after ALPN
# negotiated h2 on a server with `http2 on`).  On HTTP/1.1 the module's own
# reader requires a positive Content-Length, so a chunked body must be 400
# and nothing may be stored.
rm -f "/var/upload/$FOLDER/t12-chunked.bin"
STATUS=$(python3 - <<'PY'
import socket
body = open("/tmp/1112.txt", "rb").read()
req = (b"POST /upload-sync/ HTTP/1.1\r\nHost: files.domain.com\r\n"
       b"Content-Disposition: attachment\"\r\n"
       b"Content-Type: application/octet-stream\r\n"
       b"X-Session-ID: t12-chunked.bin\r\n"
       b"Transfer-Encoding: chunked\r\n\r\n"
       + ("%x\r\n" % len(body)).encode() + body + b"\r\n0\r\n\r\n")
s = socket.create_connection(("127.0.0.1", 80), 5)
s.sendall(req)
print(s.recv(4096).split(b"\r\n", 1)[0].decode())
s.close()
PY
)
echo "  T12 status-line: $STATUS"
case "$STATUS" in *" 400"*) ok "T12 h1 chunked (unknown length) -> 400";; *) bad "T12 expected 400 on chunked (got: $STATUS)";; esac
if [ ! -e "/var/upload/$FOLDER/t12-chunked.bin" ]; then ok "T12 nothing stored for chunked body"; else bad "T12 stored file for unknown-length h1 body!"; fi

# ---------- T13: built-in hash variables vs hashlib/zlib --------------------
# /upload (test-hashes.conf) rewrites the file into a multipart body whose
# fields are $upload_file_md5(_uc)/sha1/sha256/sha512/crc32; the stub backend
# dumps that body to /tmp/backend-body.bin for reference comparison.
cp $HERE/test-hashes.conf /etc/nginx/conf.d/zz-test-hashes.conf
nginx -t >/tmp/t13.nginx-t.log 2>&1 && nginx -s reload && sleep 0.7 || { bad "T13 nginx reload with hashes conf failed"; cat /tmp/t13.nginx-t.log; }
rm -f /tmp/backend-body.bin
code=$(curl -s -o /tmp/t13.resp -w '%{http_code}' -X POST \
  -H "Folder: $FOLDER" -H "Host: hash-test.local" \
  -F "file=@/tmp/1112.txt;type=application/octet-stream" \
  "http://127.0.0.1:8083/upload/")
[ "$code" = 200 ] && ok "T13 hash-upload reaches backend (200)" || bad "T13 status (got $code)"
python3 - <<'PY' > /tmp/t13.diff
import hashlib, re, zlib
body = open("/tmp/backend-body.bin", "rb").read()
data = open("/tmp/1112.txt", "rb").read()
exp = {
    "md5":     hashlib.md5(data).hexdigest(),
    "md5_uc":  hashlib.md5(data).hexdigest().upper(),
    "sha1":    hashlib.sha1(data).hexdigest(),
    "sha256":  hashlib.sha256(data).hexdigest(),
    "sha512":  hashlib.sha512(data).hexdigest(),
    "crc32":   "%08x" % (zlib.crc32(data) & 0xFFFFFFFF),
}
for k, want in exp.items():
    m = re.search(('name="%s"\r\n\r\n([0-9a-fA-F]*)' % k).encode(), body)
    got = m.group(1).decode() if m else "MISSING"
    print("OK %s" % k if got == want else "BAD %s got=%s want=%s" % (k, got, want))
PY
while read -r st k rest; do
  if [ "$st" = OK ]; then ok "T13 $k == hashlib/zlib reference"; else bad "T13 $k mismatch: $rest"; fi
done < /tmp/t13.diff

# ---------- T14: GOST hashes against the REAL cpverify ----------------------
# Real CryptoPro 5.0.13003 cpverify (inputs/linux-amd64_redos.tgz, package
# lsb-cprocsp-rdr-64) is kept in /opt/cprocsp-real; the module execs the fixed
# CPROCSP_BIN path, so the real binary is swapped in for these checks and the
# deterministic shim restored afterwards (rerun-safe).
REALCVP=/opt/cprocsp-real/bin/amd64/cpverify
CPROCSP_TGZ="${CPROCSP_TGZ:-$HERE/inputs/linux-amd64_redos.tgz}"
if [ ! -x "$REALCVP" ] && [ ! -f "$CPROCSP_TGZ" ]; then
  ok "T14 skipped (no CryptoPro dist; set CPROCSP_TGZ=/path/linux-amd64_redos.tgz)"
else
if [ ! -x "$REALCVP" ]; then
  T=$(mktemp -d)
  tar -xzf "$CPROCSP_TGZ" -C "$T" --wildcards 'linux-amd64/lsb-cprocsp-rdr-64-*.rpm' \
    && RPM=$(ls "$T"/linux-amd64/lsb-cprocsp-rdr-64-*.rpm | head -1) \
    && mkdir -p "$T/x" && ( cd "$T/x" && rpm2cpio "$RPM" | python3 -I $HERE/cpio_extract.py bin/amd64/cpverify ) \
    && install -d /opt/cprocsp-real/bin/amd64 \
    && install -m 0755 "$T/x/opt/cprocsp/bin/amd64/cpverify" "$REALCVP"
  rm -rf "$T"
fi
if "$REALCVP" -mk /etc/hostname -alg GR3411_2012_256 >/dev/null 2>&1; then
  ok "T14 real cpverify (5.0.13003) executes"
else
  bad "T14 real cpverify cannot run (libstdc++? dnf -y install libstdc++)"
fi
install -m 0755 "$REALCVP" /opt/cprocsp/bin/amd64/cpverify

check_gost() {  # $1 = Hash-Mode alg, $2 = expected hex length
  local alg=$1 len=$2 sid="t14-$1.bin" code got want
  code=$(curl -s -D /tmp/t14.h -o /dev/null -w '%{http_code}' -X POST \
    -H "Folder: $FOLDER" -H "Host: gost-test.local" \
    -H 'Content-Disposition: attachment"' -H "X-Session-ID: $sid" \
    -H "Hash-Mode: $alg" \
    --data-binary @/tmp/1112.txt "http://127.0.0.1:8081/upload-sync/")
  if [ "$code" != 200 ]; then bad "T14 $alg upload status (got $code)"; return; fi
  got=$(hdr GOST-Hash /tmp/t14.h)
  # same argv the module builds (ngx_http_upload_gost_hash): GR3411 gets the
  # -inverted_halfbytes 1 default, 2012 modes run without it
  if [ "$alg" = GR3411 ]; then
    want=$("$REALCVP" -mk "/var/upload/$FOLDER/$sid" -alg GR3411 -inverted_halfbytes 1 | tr -d '\r\n')
  else
    want=$("$REALCVP" -mk "/var/upload/$FOLDER/$sid" -alg "$alg" | tr -d '\r\n')
  fi
  if [ -n "$got" ] && [ "$got" = "$want" ] && [ "${#got}" -eq "$len" ]; then
    ok "T14 GOST-Hash == real cpverify for $alg ($len hex)"
  else
    bad "T14 $alg: header(len ${#got})=$got real(len ${#want})=$want"
  fi
}
check_gost GR3411 64
check_gost GR3411_2012_256 64
check_gost GR3411_2012_512 128
# back to the deterministic shim so a rerun of T9-T11 sees it first
install -m 0755 "$HERE/cpverify.sh" /opt/cprocsp/bin/amd64/cpverify
fi  # CryptoPro available (T14 skip guard)

# ---------- T15: h2 HEADERS+END_STREAM without body -> 400, worker alive ----
# A HEADERS frame with END_STREAM and no DATA leaves the stream with an
# unknown length and chunked unset (the core only sets chunked while the
# stream stays open), so the read callback runs synchronously with
# rb->bufs == NULL.  The module must answer 400 here and keep the worker
# alive - never finalize a file that was never started.
if ! [ -e /etc/nginx/h2-test.crt ]; then
    openssl req -x509 -newkey rsa:2048 -nodes -days 365 \
        -keyout /etc/nginx/h2-test.key -out /etc/nginx/h2-test.crt \
        -subj /CN=h2-test.local >/dev/null 2>&1
fi
cp $HERE/test-h2.conf /etc/nginx/conf.d/zz-test-h2.conf
nginx -t >/tmp/t15.nginx-t.log 2>&1 && nginx -s reload && sleep 0.7 \
    || { bad "T15 nginx reload with h2 conf failed"; cat /tmp/t15.nginx-t.log; }
: > /var/log/nginx/error.log   # fresh log for T15-T18 assertions
mkdir -p /var/upload/h2test && chown nginx:nginx /var/upload/h2test
rm -f "/var/upload/h2test/t15-endstream.bin" "/var/upload/h2test/h2-nocl.bin"
ST=$(python3 -I "$HERE/h2-endstream.py" 2>/dev/null)
echo "  T15 h2 no-DATA status: $ST"
[ "$ST" = "400" ] && ok "T15 h2 END_STREAM without body -> 400" || bad "T15 expected 400 (got: $ST)"
if [ ! -e "/var/upload/h2test/t15-endstream.bin" ]; then ok "T15 nothing stored for no-DATA stream"; else bad "T15 stored file for no-DATA stream!"; fi
ST=$(python3 -I "$HERE/h2-nocl.py" 2>/dev/null | sed 's/.*status: //')
[ "$ST" = "200" ] && ok "T15 control: h2 no-CL streaming still 200" || bad "T15 h2 streaming control broke (got: $ST)"
code=$(curl -s -o /tmp/t15.b -w '%{http_code}' -X POST \
  -H "Folder: $FOLDER" -H "Host: $HOST" \
  -H 'Content-Disposition: attachment"' -H "X-Session-ID: t15-live.txt" \
  --data-binary @/tmp/1112.txt "$BASE/upload-sync/")
[ "$code" = 200 ] && ok "T15 worker alive after h2 probe" || bad "T15 worker dead (got $code)"
if grep -q 'signal 11 (SIGSEGV)' /var/log/nginx/error.log; then bad "T15 SIGSEGV logged!"; else ok "T15 no SIGSEGV logged"; fi
rm -f /etc/nginx/conf.d/zz-test-h2.conf; nginx -s reload; sleep 0.5

# ---------- T16: malformed upload headers answered with 400 -----------------
# Malformed Content-Disposition / X-Session-ID / Content-Range must get a
# 400 response, never a silent connection close.
STATUS=$(python3 - <<'PY'
import socket
body = open("/tmp/1112.txt", "rb").read()
req = (b"POST /upload-sync/ HTTP/1.1\r\nHost: files.domain.com\r\n"
       b"Content-Disposition: attachment; filename=\"unclosed\r\n"
       b"Content-Type: application/octet-stream\r\n"
       b"X-Session-ID: t16-cd.bin\r\n"
       + ("Content-Length: %d\r\n\r\n" % len(body)).encode() + body)
s = socket.create_connection(("127.0.0.1", 80), 5); s.settimeout(5)
s.sendall(req)
print(s.recv(4096).split(b"\r\n", 1)[0].decode())
s.close()
PY
)
echo "  T16 malformed CD status-line: $STATUS"
case "$STATUS" in *" 400"*) ok "T16 unterminated filename -> 400";; *) bad "T16 expected 400 on bad CD (got: $STATUS)";; esac
STATUS=$(python3 - <<'PY'
import socket
body = open("/tmp/1112.txt", "rb").read()
req = (b"POST /upload-sync/ HTTP/1.1\r\nHost: files.domain.com\r\n"
       b"Content-Disposition: attachment\"\r\n"
       b"Content-Type: application/octet-stream\r\n"
       b"X-Session-ID:\r\n"
       + ("Content-Length: %d\r\n\r\n" % len(body)).encode() + body)
s = socket.create_connection(("127.0.0.1", 80), 5); s.settimeout(5)
s.sendall(req)
print(s.recv(4096).split(b"\r\n", 1)[0].decode())
s.close()
PY
)
echo "  T16 empty session status-line: $STATUS"
case "$STATUS" in *" 400"*) ok "T16 empty Session-ID -> 400";; *) bad "T16 expected 400 on empty session (got: $STATUS)";; esac
STATUS=$(python3 - <<'PY'
import socket
body = open("/tmp/1112.txt", "rb").read()
req = (b"POST /upload-sync/ HTTP/1.1\r\nHost: files.domain.com\r\n"
       b"Content-Disposition: attachment\"\r\n"
       b"Content-Type: application/octet-stream\r\n"
       b"X-Session-ID: t16-cr.bin\r\n"
       b"Content-Range: 0-999/1000\r\n"          # missing 'bytes ' unit
       + ("Content-Length: %d\r\n\r\n" % len(body)).encode() + body)
s = socket.create_connection(("127.0.0.1", 80), 5); s.settimeout(5)
s.sendall(req)
print(s.recv(4096).split(b"\r\n", 1)[0].decode())
s.close()
PY
)
echo "  T16 bad Content-Range status-line: $STATUS"
case "$STATUS" in *" 400"*) ok "T16 Content-Range without 'bytes' unit -> 400";; *) bad "T16 expected 400 on bad range unit (got: $STATUS)";; esac
if [ ! -e "/var/upload/$FOLDER/t16-cd.bin" ] && [ ! -e "/var/upload/$FOLDER/t16-cr.bin" ]; then ok "T16 nothing stored for rejected headers"; else bad "T16 stored file for rejected request!"; fi

# ---------- T17: hashed state-store dirs created on demand ------------------
# The state file name is hashed into <state>/X/XY/<session>.state; the
# hashed levels must be created on demand or merge fails with ENOENT on a
# fresh installation.  Wipe the levels and re-run a resumable upload.
find /var/lib/nginx/tmp/proxy -mindepth 1 -maxdepth 2 -type d -exec rm -rf {} + 2>/dev/null
code1=$(curl -s -o /tmp/t17a.b -w '%{http_code}' -X POST \
  -H "Folder: $FOLDER" -H "Host: $HOST" \
  -H 'Content-Disposition: attachment"' -H "X-Session-ID: t17-state.txt" \
  -H "Content-Range: bytes 0-$((H - 1))/$SIZE" \
  --data-binary @/tmp/part1 "$BASE/upload-sync/")
code2=$(curl -s -o /tmp/t17b.b -w '%{http_code}' -X POST \
  -H "Folder: $FOLDER" -H "Host: $HOST" \
  -H 'Content-Disposition: attachment"' -H "X-Session-ID: t17-state.txt" \
  -H "Content-Range: bytes ${H}-$((SIZE - 1))/$SIZE" \
  --data-binary @/tmp/part2 "$BASE/upload-sync/")
echo "  T17 statuses=$code1,$code2"
if same_file /tmp/1112.txt "/var/upload/$FOLDER/t17-state.txt"; then ok "T17 merge works on fresh state store"; else bad "T17 merge broken on fresh state store ($code1/$code2)"; fi
if find /var/lib/nginx/tmp/proxy -mindepth 2 -maxdepth 2 -type d | grep -q .; then ok "T17 hashed state dirs recreated"; else bad "T17 hashed state dirs missing"; fi

# ---------- T18: gost_hash_timeout + failed cpverify publishes nothing -----
cp $HERE/test-gost.conf /etc/nginx/conf.d/zz-test-gost.conf
nginx -t >/tmp/t18.nginx-t.log 2>&1 && nginx -s reload && sleep 0.7 \
    || { bad "T18 nginx reload with upload-to failed"; cat /tmp/t18.nginx-t.log; }
# hung cpverify: never writes, never exits; /upload-to has timeout 1s
printf '#!/bin/sh\nexec sleep 5\n' > /tmp/cvp-slow.sh
install -m 755 /tmp/cvp-slow.sh /opt/cprocsp/bin/amd64/cpverify
T0=$(date +%s)
code=$(curl -s -D /tmp/t18.h -o /tmp/t18.b -w '%{http_code}' -X POST \
  -H "Folder: $FOLDER" -H "Host: gost-test.local" \
  -H 'Content-Disposition: attachment"' -H "X-Session-ID: 1112-to.txt" \
  -H "Hash-Mode: GR3411_2012_256" \
  --data-binary @/tmp/1112.txt "http://127.0.0.1:8081/upload-to/")
TD=$(( $(date +%s) - T0 ))
[ "$code" = 200 ] && ok "T18 hung cpverify still 200" || bad "T18 status (got $code)"
if grep -qi '^GOST-Hash:' /tmp/t18.h; then bad "T18 GOST-Hash published after timeout"; else ok "T18 no GOST-Hash after timeout"; fi
[ "$TD" -le 4 ] && ok "T18 deadline enforced (${TD}s < timeout+slack)" || bad "T18 worker blocked ${TD}s"
grep -q 'timed out' /var/log/nginx/error.log && ok "T18 timeout logged" || bad "T18 no timeout log line"
# cpverify that PRINTS a hash but exits nonzero must not publish it
printf '#!/bin/sh\nprintf "deadbeef\\n"\nexit 3\n' > /tmp/cvp-fail.sh
install -m 755 /tmp/cvp-fail.sh /opt/cprocsp/bin/amd64/cpverify
code=$(curl -s -D /tmp/t18b.h -o /tmp/t18b.b -w '%{http_code}' -X POST \
  -H "Folder: $FOLDER" -H "Host: gost-test.local" \
  -H 'Content-Disposition: attachment"' -H "X-Session-ID: 1112-fail.txt" \
  -H "Hash-Mode: GR3411_2012_256" \
  --data-binary @/tmp/1112.txt "http://127.0.0.1:8081/upload-sync/")
[ "$code" = 200 ] && ok "T18 cpverify exit!=0 still 200" || bad "T18 status on exit!=0 (got $code)"
if grep -qi '^GOST-Hash:' /tmp/t18b.h; then bad "T18 hash published from failed cpverify run!"; else ok "T18 no GOST-Hash when cpverify exits nonzero"; fi
grep -q 'did not exit successfully' /var/log/nginx/error.log && ok "T18 nonzero exit logged" || bad "T18 no nonzero-exit log line"
# back to the good shim; worker must be fully healthy
install -m 755 $HERE/cpverify.sh /opt/cprocsp/bin/amd64/cpverify
code=$(curl -s -D /tmp/t18c.h -o /tmp/t18c.b -w '%{http_code}' -X POST \
  -H "Folder: $FOLDER" -H "Host: gost-test.local" \
  -H 'Content-Disposition: attachment"' -H "X-Session-ID: 1112-live.txt" \
  -H "Hash-Mode: GR3411_2012_256" \
  --data-binary @/tmp/1112.txt "http://127.0.0.1:8081/upload-sync/")
{ [ "$code" = 200 ] && [ "$(hdr GOST-Hash /tmp/t18c.h)" = "$E64" ]; } \
  && ok "T18 worker healthy after timeout/failure" || bad "T18 worker unhealthy (code $code, hash $(hdr GOST-Hash /tmp/t18c.h))"

# ---------- summary ----------------------------------------------------------
pkill -f /tmp/backend.py 2>/dev/null
echo
echo "================ RESULT: $PASS passed, $FAIL failed ================"
[ "$FAIL" = 0 ]
