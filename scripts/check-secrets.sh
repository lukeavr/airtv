#!/bin/sh
# Fails if a tracked file seems to hold a key, a link with a token or a home network address.
patterns='(token|api_?key|apikey|secret)=[A-Za-z0-9_-]{12,}'
patterns="$patterns|Bearer +[A-Za-z0-9._-]{16,}"
patterns="$patterns|eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}"
patterns="$patterns|gh[pousr]_[A-Za-z0-9]{20,}|BEGIN [A-Z ]*PRIVATE KEY"
patterns="$patterns|(^|[^0-9.])(192\.168\.[0-9]{1,3}|10\.[0-9]{1,3}\.[0-9]{1,3}|172\.(1[6-9]|2[0-9]|3[01])\.[0-9]{1,3})\.[0-9]{1,3}([^0-9.]|$)"
patterns="$patterns|([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}"

# -l lists file names only, so a leaked value is not printed in the build log.
found=$(git grep -I -l -E "$patterns" -- . ':!scripts/check-secrets.sh')
if [ -n "$found" ]; then
  echo "Possible key, link or home address in:"
  echo "$found"
  exit 1
fi
echo "No keys, links or home addresses found."
