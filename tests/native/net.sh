#!/usr/bin/env bash
# The connection outlives a game that stands still for longer than the timeout (loading a world), on either end. About 40 s.
cd "$(git rev-parse --show-toplevel)"; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; I=third_party/enet/include
H=(-DHAS_FCNTL=1 -DHAS_POLL=1 -DHAS_GETADDRINFO=1 -DHAS_GETNAMEINFO=1 -DHAS_INET_PTON=1 -DHAS_INET_NTOP=1 -DHAS_MSGHDR_FLAGS=1 -DHAS_SOCKLEN_T=1)
for f in third_party/enet/*.c; do case $f in *win32*) ;; *) gcc -w -O2 "${H[@]}" -I$I -c "$f" -o "$T/$(basename "$f" .c).o" || exit 1;; esac; done
g++ -std=c++20 -O1 -g -fsanitize=thread -I$I tests/native/net_test.cpp src/native/votvmp/net.cpp "$T"/*.o -o "$T/net" && setarch -R "$T/net"
