# nginx-upload-module

[![Build Status](https://travis-ci.org/fdintino/nginx-upload-module.svg?branch=master)](https://travis-ci.org/fdintino/nginx-upload-module)
[![codecov](https://codecov.io/gh/fdintino/nginx-upload-module/branch/master/graph/badge.svg)](https://codecov.io/gh/fdintino/nginx-upload-module)

A module for [nginx](https://www.nginx.com/) for handling file uploads using
multipart/form-data encoding ([RFC 1867](http://www.ietf.org/rfc/rfc1867.txt))
and resumable uploads according to
[this](https://github.com/fdintino/nginx-upload-module/blob/master/upload-protocol.md)
protocol.

* [Description](#description)
* [Directives](#directives)
    * [upload_pass](#upload_pass)
    * [upload_resumable](#upload_resumable)
    * [upload_store](#upload_store)
    * [upload_state_store](#upload_state_store)
    * [upload_store_access](#upload_store_access)
    * [upload_set_form_field](#upload_set_form_field)
    * [upload_aggregate_form_field](#upload_aggregate_form_field)
    * [upload_pass_form_field](#upload_pass_form_field)
    * [upload_cleanup](#upload_cleanup)
    * [upload_buffer_size](#upload_buffer_size)
    * [upload_max_part_header_len](#upload_max_part_header_len)
    * [upload_max_file_size](#upload_max_file_size)
    * [upload_limit_rate](#upload_limit_rate)
    * [upload_max_output_body_len](#upload_max_output_body_len)
    * [upload_tame_arrays](#upload_tame_arrays)
    * [upload_pass_args](#upload_pass_args)
    * [upload_merge_buffer_size](#upload_merge_buffer_size)
    * [upload_range_header_buffer_size](#upload_range_header_buffer_size)
    * [upload_empty_fiels_names](#upload_empty_fiels_names)
    * [upload_add_header](#upload_add_header)
    * [gost_hash_calc](#gost_hash_calc)
    * [gost_hash_timeout](#gost_hash_timeout)
* [CryptoPro GOST hashes](#crypto-pro-gost-hashes)
* [HTTP/2 support](#http-2-support)
* [Example configuration](#example-configuration)
* [Build and test](#build-and-test)
* [License](#license)

## Description

The module parses request body storing all files being uploaded to a
directory specified by [`upload_store`](#upload_store) directive. The
files are then being stripped from body and altered request is then
passed to a location specified by [`upload_pass`](#upload_pass)
directive, thus allowing arbitrary handling of uploaded files. Each of
file fields are being replaced by a set of fields specified by
[`upload_set_form_field`](#upload_set_form_field) directive. The
content of each uploaded file then could be read from a file specified
by $upload_tmp_path variable or the file could be simply moved to
ultimate destination. Removal of output files is controlled by directive
[`upload_cleanup`](#upload_cleanup). If a request has a method other than
POST, the module returns error 405 (Method not allowed). Requests with
such methods could be processed in alternative location via
[`error_page`](http://nginx.org/en/docs/http/ngx_http_core_module.html#error_page)
directive.

## Directives

### upload_pass

**Syntax:** <code><b>upload_pass</b> <i>location</i></code><br>
**Default:** —<br>
**Context:** `server,location`

Specifies location to pass request body to. File fields will be stripped
and replaced by fields, containing necessary information to handle
uploaded files.

### upload_resumable

**Syntax:** <code><b>upload_resumable</b> on | off</code><br>
**Default:** `upload_resumable off`<br>
**Context:** `main,server,location`

Enables resumable uploads.

### upload_store

**Syntax:** <code><b>upload_store</b> <i>directory</i> [<i>level1</i> [<i>level2</i>]] ...</code><br>
**Default:** —<br>
**Context:** `server,location`

Specifies a directory to which output files will be saved to. The
directory could be hashed. In this case all subdirectories should exist
before starting nginx.

### upload_state_store

**Syntax:** <code><b>upload_state_store</b> <i>directory</i> [<i>level1</i> [<i>level2</i>]] ...</code><br>
**Default:** —<br>
**Context:** `server,location`

Specifies a directory that will contain state files for resumable
uploads. The directory could be hashed. In this case all subdirectories
should exist before starting nginx.

### upload_store_access

**Syntax:** <code><b>upload_store_access</b> <i>mode</i></code><br>
**Default:** `upload_store_access user:rw`<br>
**Context:** `server,location`

Specifies access mode which will be used to create output files.

### upload_set_form_field

**Syntax:** <code><b>upload_set_form_field</b> <i>name</i> <i>value</i></code><br>
**Default:** —<br>
**Context:** `server,location`

Specifies a form field(s) to generate for each uploaded file in request
body passed to backend. Both `name` and `value` could contain following
special variables:

  - `$upload_field_name`: the name of original file field
  - `$upload_content_type`: the content type of file uploaded
  - `$upload_file_name`: the original name of the file being uploaded
    with leading path elements in DOS and UNIX notation stripped. I.e.
    "D:\\Documents And Settings\\My Dcouments\\My Pictures\\Picture.jpg"
    will be converted to "Picture.jpg" and "/etc/passwd" will be
    converted to "passwd".
  - `$upload_tmp_path`: the path where the content of original file is
    being stored to. The output file name consists 10 digits and
    generated with the same algorithm as in `proxy_temp_path`
    directive.

These variables are valid only during processing of one part of original
request body.

Usage example:

```nginx
upload_set_form_field $upload_field_name.name "$upload_file_name";
upload_set_form_field $upload_field_name.content_type "$upload_content_type";
upload_set_form_field $upload_field_name.path "$upload_tmp_path";
```

### upload_aggregate_form_field

**Syntax:** <code><b>upload_aggregate_form_field</b> <i>name</i> <i>value</i></code><br>
**Default:** —<br>
**Context:** `server,location`

Specifies a form field(s) containing aggregate attributes to generate
for each uploaded file in request body passed to backend. Both name and
value could contain standard nginx variables, variables from
[upload_set_form_field](#upload_set_form_field) directive and
following additional special variables:

  - `$upload_file_md5`: MD5 checksum of the file
  - `$upload_file_md5_uc`: MD5 checksum of the file in uppercase letters
  - `$upload_file_sha1`: SHA1 checksum of the file
  - `$upload_file_sha1_uc`: SHA1 checksum of the file in uppercase letters
  - `$upload_file_sha256`: SHA256 checksum of the file
  - `$upload_file_sha256_uc`: SHA256 checksum of the file in uppercase letters
  - `$upload_file_sha512`: SHA512 checksum of the file
  - `$upload_file_sha512_uc`: SHA512 checksum of the file in uppercase letters
  - `$upload_file_crc32`: hexdecimal value of CRC32 of the file
  - `$upload_file_size`: size of the file in bytes
  - `$upload_file_number`: ordinal number of file in request body

The value of a field specified by this directive is evaluated after
successful upload of the file, thus these variables are valid only at
the end of processing of one part of original request body.

**Warning:**: variables `$upload_file_md5`, `$upload_file_md5_uc`,
`$upload_file_sha1`, and `$upload_file_sha1_uc` use additional
resources to calculate MD5 and SHA1 checksums.

GOST R 34.11 hashes are not part of this set: they are computed
externally (`cpverify`) after the file is stored, so no variable exists
for them — the value is exposed only as the `GOST-Hash` response
header, see [CryptoPro GOST hashes](#crypto-pro-gost-hashes).

Usage example:

```nginx
upload_aggregate_form_field $upload_field_name.md5 "$upload_file_md5";
upload_aggregate_form_field $upload_field_name.size "$upload_file_size";

```

### upload_pass_form_field

**Syntax:** <code><b>upload_pass_form_field</b> <i>regex</i></code><br>
**Default:** —<br>
**Context:** `server,location`

Specifies a regex pattern for names of fields which will be passed to
backend from original request body. This directive could be specified
multiple times per location. Field will be passed to backend as soon as
first pattern matches. For PCRE-unaware enviroments this directive
specifies exact name of a field to pass to backend. If directive is
omitted, no fields will be passed to backend from client.

Usage example:

```nginx
upload_pass_form_field "^submit$|^description$";
```

For PCRE-unaware environments:

```nginx
upload_pass_form_field "submit";
upload_pass_form_field "description";

```

### upload_cleanup

**Syntax:** <code><b>upload_cleanup</b> <i>status/range</i> ...</code><br>
**Default:** —<br>
**Context:** `server,location`

Specifies HTTP statuses after generation of which all file successfuly
uploaded in current request will be removed. Used for cleanup after
backend or server failure. Backend may also explicitly signal errornous
status if it doesn't need uploaded files for some reason. HTTP status
must be a numerical value in range 400-599, no leading zeroes are
allowed. Ranges of statuses could be specified with a dash.

Usage example:

```nginx
upload_cleanup 400 404 499 500-505;
```

### upload_buffer_size

**Syntax:** <code><b>upload_buffer_size</b> <i>size</i></code><br>
**Default:** size of memory page in bytes<br>
**Context:** `server,location`

Size in bytes of write buffer which will be used to accumulate file data
and write it to disk. This directive is intended to be used to
compromise memory usage vs. syscall rate.

### upload_max_part_header_len

**Syntax:** <code><b>upload_max_part_header_len</b> <i>size</i></code><br>
**Default:** `512`<br>
**Context:** `server,location`

Specifies maximal length of part header in bytes. Determines the size of
the buffer which will be used to accumulate part headers.

### upload_max_file_size

**Syntax:** <code><b>upload_max_file_size</b> <i>size</i></code><br>
**Default:** `0`<br>
**Context:** `main,server,location`

Specifies maximal size of the file. Files longer than the value of this
directive will be omitted. This directive specifies "soft" limit, in the
sense, that after encountering file longer than specified limit, nginx
will continue to process request body, trying to receive remaining
files. For "hard" limit `client_max_body_size` directive must be
used. The value of zero for this directive specifies that no
restrictions on file size should be applied.

### upload_limit_rate

**Syntax:** <code><b>upload_limit_rate</b> <i>rate</i></code><br>
**Default:** `0`<br>
**Context:** `main,server,location`

Specifies upload rate limit in bytes per second. Zero means rate is
unlimited.

### upload_max_output_body_len

**Syntax:** <code><b>upload_max_output_body_len</b> <i>size</i></code><br>
**Default:** `100k`<br>
**Context:** `main,server,location`

Specifies maximal length of the output body. This prevents piling up of
non-file form fields in memory. Whenever output body overcomes specified
limit error 413 (Request entity too large) will be generated. The value
of zero for this directive specifies that no restrictions on output body
length should be applied.

### upload_tame_arrays

**Syntax:** <code><b>upload_tame_arrays</b> on | off</code><br>
**Default:** `off`<br>
**Context:** `main,server,location`

Specifies whether square brackets in file field names must be dropped
(required for PHP arrays).

### upload_pass_args

**Syntax:** <code><b>upload_pass_args</b> on | off</code><br>
**Default:** `off`<br>
**Context:** `main,server,location`

Enables forwarding of query arguments to location, specified by
[upload_pass](#upload_pass). Ineffective with named locations. Example:

```html
<form action="/upload/?id=5">
<!-- ... -->
```

```nginx
location /upload/ {
    upload_pass /internal_upload/;
    upload_pass_args on;
}

# ...

location /internal_upload/ {
    # ...
    proxy_pass http://backend;
}
```

In this example backend gets request URI "/upload?id=5". In case of
`upload_pass_args off` backend gets "/upload".

### upload_merge_buffer_size

**Syntax:** <code><b>upload_merge_buffer_size</b> <i>size</i></code><br>
**Default:** page size<br>
**Context:** `main,server,location`

Size in bytes of the buffer used when merging uploaded ranges into the
state file. Values below half a memory page are raised to half a page.

### upload_range_header_buffer_size

**Syntax:** <code><b>upload_range_header_buffer_size</b> <i>size</i></code><br>
**Default:** 4k<br>
**Context:** `main,server,location`

Size in bytes of the buffer that accumulates the `Range` response header
for resumable uploads (`$upload_content_range` reflects the progress
reported through it).

### upload_empty_fiels_names

**Syntax:** <code><b>upload_empty_fiels_names</b> on | off</code><br>
**Default:** `off`<br>
**Context:** `main,server,location`

Allows form fields with empty names in the uploaded body (directive name
keeps the historical typo for configuration compatibility).

### upload_add_header

**Syntax:** <code><b>upload_add_header</b> <i>name</i> <i>value</i></code><br>
**Default:** —<br>
**Context:** `main,server,location`

Adds a response header with the specified name and value (templates may
contain upload variables) after the file has been processed.

### gost_hash_calc

**Syntax:** <code><b>gost_hash_calc</b> on | off</code><br>
**Default:** `off`<br>
**Context:** `main,server,location`

Enables GOST R 34.11 hash calculation of the stored file via the external
`cpverify` binary; see [CryptoPro GOST hashes](#crypto-pro-gost-hashes).

### gost_hash_timeout

**Syntax:** <code><b>gost_hash_timeout</b> `seconds`</code><br>
**Default:** `30`<br>
**Context:** `main,server,location`

How long a single `cpverify` run may take.  When the deadline expires the
process is killed and the request is served without the `GOST-Hash` header
(the upload itself is unaffected).  `0` disables the deadline.

## CryptoPro GOST hashes

With `gost_hash_calc on` the module computes a GOST R 34.11 hash of the
stored file and returns it in the `GOST-Hash` response header. The client
picks the algorithm with the `Hash-Mode` request header (case-insensitive):

| `Hash-Mode` | algorithm | `GOST-Hash` value |
|---|---|---|
| `GR3411` | GOST R 34.11-94 | 64 hex digits |
| `GR3411_2012_256` | GOST R 34.11-2012, 256-bit | 64 hex digits |
| `GR3411_2012_512` | GOST R 34.11-2012, 512-bit | 128 hex digits |

A request without `Hash-Mode` is served without a hash; an unrecognized
value is logged (`Hash-Mode is malformed …`) and the hash is skipped. In
both cases the upload itself is unaffected.

Requesting a hash — a normal raw upload plus the `Hash-Mode` header:

```
curl -X POST http://files.example.com/upload-sync/ \
  -H 'Folder: myfolder' \
  -H 'Content-Disposition: attachment' \
  -H 'X-Session-ID: report.pdf' \
  -H 'Hash-Mode: GR3411_2012_256' \
  --data-binary @report.pdf
```

The response is the usual upload answer plus one header:

```
HTTP/1.1 200 OK             (with upload_pass: the backend's status)
GOST-Hash: 6b31ff5ce…          (64 hex digits; 128 for GR3411_2012_512)
```

For a resumable upload add `Content-Range` to each part request as
usual; only the request that completes the file answers with
`GOST-Hash`:

```
curl -X POST http://files.example.com/upload/ \
  -H 'Folder: myfolder' \
  -H 'Content-Disposition: attachment' \
  -H 'X-Session-ID: big.iso' \
  -H 'Hash-Mode: GR3411_2012_512' \
  -H 'Content-Range: bytes 0-1048575/4194304' \
  --data-binary @part1.bin      # -> 201 Created, no GOST-Hash yet
```

After the file is stored, the module runs

```
/opt/cprocsp/bin/amd64/cpverify -mk <stored-file-path> -alg <Hash-Mode> [-inverted_halfbytes 1]
```

(`-inverted_halfbytes 1` is passed for `GR3411`, the CryptoPro default
for that algorithm) and copies the hash printed on the first line of
stdout verbatim into the header. With resumable uploads
(`upload_resumable on`) the hash covers the complete merged file and is
added to the final response only — intermediate part responses never
carry it.

The hash runs synchronously: the request completes once `cpverify` exits
or the `gost_hash_timeout` deadline expires. The binary comes from
CryptoPro CSP (`lsb-cprocsp-rdr-64` package); hash-only mode needs no
license. If the binary is missing, times out or exits non-zero, the
request is served normally and the `GOST-Hash` header is omitted (the
error is logged). The binary is executed with a real argv
(`fork`/`execv`) — shell metacharacters in storage paths are inert.

## HTTP/2 support

Uploads work over HTTP/2 as well as HTTP/1.x. Because HTTP/2 (and above)
allows bodies with no `Content-Length` header, such requests are handled
by nginx's core body reader — but **only on genuine HTTP/2 streams**:
HTTP/1.1 bodies still require `Content-Length`, and e.g.
`Transfer-Encoding: chunked` is refused with 400. Bodies of unknown
length over HTTP/3 are likewise refused (400), matching the module's
HTTP/1.x contract.

## Example configuration

```nginx
server {
    client_max_body_size 100m;
    listen 80;

    # Upload form should be submitted to this location
    location /upload/ {
        # Pass altered request body to this location
        upload_pass @test;

        # Store files to this directory
        # The directory is hashed, subdirectories 0 1 2 3 4 5 6 7 8 9 should exist
        upload_store /tmp 1;

        # Allow uploaded files to be read only by user
        upload_store_access user:r;

        # Set specified fields in request body
        upload_set_form_field $upload_field_name.name "$upload_file_name";
        upload_set_form_field $upload_field_name.content_type "$upload_content_type";
        upload_set_form_field $upload_field_name.path "$upload_tmp_path";

        # Inform backend about hash and size of a file
        upload_aggregate_form_field "$upload_field_name.md5" "$upload_file_md5";
        upload_aggregate_form_field "$upload_field_name.size" "$upload_file_size";

        upload_pass_form_field "^submit$|^description$";

        upload_cleanup 400 404 499 500-505;
    }

    # Pass altered request body to a backend
    location @test {
        proxy_pass http://localhost:8080;
    }
}
```

```html
<form name="upload" method="POST" enctype="multipart/form-data" action="/upload/">
<input type="file" name="file1">
<input type="file" name="file2">
<input type="hidden" name="test" value="value">
<input type="submit" name="submit" value="Upload">
</form>
```

## Build and test

As a dynamic module, build nginx with `--with-compat` (and the same
configure args the module will use; `--with-debug` if your config logs at
`debug` level):

```sh
./configure --with-compat --add-dynamic-module=<path-to-this-repo> <core args>
make modules    # objs/ngx_http_upload_module.so
```

`load_module` is a **main-context** directive — put it (or an
`include /etc/nginx/modules/*.conf;`) at the TOP LEVEL of `nginx.conf`,
before `events {}`. Swapping the `.so` requires a full nginx restart;
`nginx -s reload` does not re-dlopen modules.

The repository ships a reproducible test environment: **docker/**
(RED OS 8.0c base image; compiles nginx 1.30.9 + this module, deploys the
acceptance config from **tests/** and runs the suite — expected
`RESULT: 67 passed, 0 failed` without CryptoPro, 70 with it; see
[docker/README.md](docker/README.md)). The suite covers the raw and
multipart flows, resumable ranges, checksum variables (md5/sha1/sha256/
sha512/crc32 vs reference digests), GOST hashing (hermetic fake `cpverify`
plus optional real-CryptoPro comparison), header/path validation and
HTTP/2 behaviour.

## License

The above-described module is an addition to
[nginx](https://www.nginx.com/) web-server, nevertheless they are
independent products. The license of above-described module is
[BSD](http://en.wikipedia.org/wiki/BSD_license) You should have received
a copy of license along with the source code. By using the materials
from this site you automatically agree to the terms and conditions of
this license. If you don't agree to the terms and conditions of this
license, you must immediately remove from your computer all materials
downloaded from this site.
