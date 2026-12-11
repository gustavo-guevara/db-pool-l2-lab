#!/usr/bin/env bash
# The pool as the app sees it: max, total, active (borrowed), idle (free), waiting (threads in line).
for i in 1 2 3; do
  systemctl is-active -q accounts-api@$i && echo "accounts-api@$i: $(curl -s -m 3 localhost:809$i/pool || echo 'no answer')"
done
true
