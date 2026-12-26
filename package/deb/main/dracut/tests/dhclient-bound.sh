#!/bin/sh
set -eu

handler=$1
tmp=$(mktemp -d)
netif=${tmp##*/}
trap 'rm -rf -- "$tmp"; rm -f -- "/tmp/dhclient.$netif.dhcpopts" "/tmp/net.$netif.up"' EXIT

run_bound() {
    mkdir -p "$tmp/initqueue/finished"
    env -i PATH="$PATH" reason=BOUND interface="$netif" hookdir="$tmp" \
        new_ip_address=192.0.2.10 new_subnet_mask=255.255.255.0 \
        new_classless_static_routes="$1" sh -c '
            getarg() { return 1; }
            getargbool() { return 1; }
            ip_to_var() { return 1; }
            ip() { :; }
            arping2() { return 1; }
            . "$1"
        ' dhclient-bound "$handler" 2> "$tmp/stderr"
    if [ -s "$tmp/stderr" ]; then
        cat "$tmp/stderr" >&2
        return 1
    fi
}

check_routes() {
    awk '/^\/sbin\/ip route replace /' "$tmp/initqueue/setup_net_$netif.sh" > "$tmp/routes"
    diff -u "$tmp/expected" "$tmp/routes"
}

printf '%s\n' \
    "/sbin/ip route replace 198.51.100.0/24 via 192.0.2.1 dev $netif" \
    "/sbin/ip route replace 0.0.0.0/0 via 192.0.2.254 dev $netif" > "$tmp/expected"
run_bound '24.198.51.100.192.0.2.1 0 192 0 2 254'
check_routes

# The final route needs another gateway octet. The two complete routes still apply.
run_bound '24.198.51.100.192.0.2.1 0 192 0 2 254 24 203 0 113 192 0 2'
check_routes

# A nonnumeric gateway octet must not be written to the generated hook.
: > "$tmp/expected"
run_bound '24 198 51 100 192 0 invalid 1'
check_routes
printf '%s\n' 'BOUND generated the expected option 121 routes and rejected incomplete or nonnumeric input'
