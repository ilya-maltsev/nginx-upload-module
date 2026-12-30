import socket, ssl, struct, sys

def frame(t, flags, sid, payload=b""):
    return struct.pack("!I", len(payload))[1:] + bytes([t, flags]) + struct.pack("!I", sid) + payload

def lit(idx, name=None, val=None):
    if idx is not None and name is None:  # indexed
        return bytes([0x80 | idx])
    out = bytearray([0x40])                # literal, incremental indexing
    if idx is not None:
        out.append(idx)
    else:
        out.append(len(name)); out += name.encode()
    out.append(len(val)); out += val.encode()
    return bytes(out)

hdrs  = lit(3) + lit(7) + b"" + bytes([8]) + b"/upload/" + b"" + bytes([13]) + b"h2-test.local"
for k, v in [("backend","127.0.0.1:8199"), ("folder","h2test"),
             ("content-disposition","attachment\""), ("content-type","application/octet-stream"), ("x-session-id","h2-nocl.bin")]:
    hdrs += lit(None, k, v)
# NOTE: deliberately NO content-length header here.

ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
ctx.check_hostname = False; ctx.verify_mode = ssl.CERT_NONE
ctx.set_alpn_protocols(["h2"])
s = ctx.wrap_socket(socket.create_connection(("127.0.0.1", 8443), 5))
assert s.selected_alpn_protocol() == "h2"
s.sendall(b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n" + frame(4, 0, 0))
s.sendall(frame(1, 0x4, 1, hdrs))          # HEADERS END_HEADERS
body = b"hello-from-http2-without-content-length" * 4
s.sendall(frame(0, 0x1, 1, body))          # DATA END_STREAM
s.settimeout(3)
data = b""
try:
    while True:
        b = s.recv(4096)
        if not b: break
        data += b
except socket.timeout: pass
i = 0; status = "?"
while i + 8 <= len(data):
    ln = int.from_bytes(data[i:i+3], "big"); t = data[i+3]; fl = data[i+4]; sid = int.from_bytes(data[i+5:i+9], "big") & 0x7fffffff
    p = data[i+9:i+9+ln]
    if t == 1 and sid == 1 and p:
        b0 = p[0]
        status = {0x88:200, 0x8a:204, 0x8c:400, 0x8d:404, 0x8e:405, 0x8f:500}.get(b0, "raw:0x%02x" % b0)
    i += 9 + ln
print("ALPN=h2, status:", status)
