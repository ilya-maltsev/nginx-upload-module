#!/bin/bash
# Fake CryptoPro cpverify used ONLY inside the runtime test container.
# Records argv (one arg per line; proves the module passes the path as execv
# argv, never via a shell) and emits 208 hex chars + LF.  The module must
# truncate to the mode's hash_len (64/128) and stop at the newline.
printf '%s\n' "$@" > /tmp/cpverify-args.txt
printf '0123456789abcdef%.0s' {1..13}
printf '\n'
