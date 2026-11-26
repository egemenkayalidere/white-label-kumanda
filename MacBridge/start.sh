#!/bin/zsh
set -eu
address=${KUMANDA_BIND_ADDRESS:-}
if (( $# )) && [[ $1 != -* ]]; then
    address=$1
    shift
fi
if [[ -z "$address" ]]; then
    interface=$(/sbin/route -n get default 2>/dev/null | /usr/bin/awk '$1 == "interface:" { print $2 }')
    if [[ -n "$interface" ]]; then
        address=$(/usr/sbin/ipconfig getifaddr "$interface" || true)
    fi
fi
if [[ -z "$address" ]]; then
    print -u2 "Set KUMANDA_BIND_ADDRESS or pass the Mac's private IPv4 address."
    exit 2
fi
exec python3 "${0:A:h}/bridge.py" --address "$address" "$@"
