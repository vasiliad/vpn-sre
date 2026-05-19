#!/usr/bin/env python3
"""vpn-sre DDNS — keep CF A-record in sync with current public IP.

Runs on the VPS itself (or anywhere with internet + creds). Reads env from
/etc/vpn-sre/ddns.env or environment. Designed to be invoked by systemd timer
every 5 minutes.

Required env:
  CF_TOKEN     Cloudflare API token (Zone.DNS:Edit)
  ZONE_ID      Cloudflare zone ID
  RECORD_ID    DNS record ID to update
  RECORD_NAME  hostname (e.g. vpn.example.com) — defaults to record's current name
"""
import json
import os
import sys
import time
import urllib.request

CF_TOKEN = os.environ["CF_TOKEN"]
ZONE_ID = os.environ["ZONE_ID"]
RECORD_ID = os.environ["RECORD_ID"]
RECORD_NAME = os.environ.get("RECORD_NAME")
TS_FMT = "%Y-%m-%d %H:%M:%S"


def http(method, url, data=None):
    headers = {"Authorization": f"Bearer {CF_TOKEN}", "Content-Type": "application/json"}
    req = urllib.request.Request(url, method=method, headers=headers)
    if data is not None:
        req.data = json.dumps(data).encode()
    with urllib.request.urlopen(req, timeout=15) as r:
        return json.load(r)


def current_public_ip():
    for url in ("https://api.ipify.org", "https://ifconfig.me/ip", "https://icanhazip.com"):
        try:
            with urllib.request.urlopen(url, timeout=10) as r:
                return r.read().decode().strip()
        except Exception:
            continue
    raise RuntimeError("All IP-detection services failed")


def main():
    actual = current_public_ip()
    base = f"https://api.cloudflare.com/client/v4/zones/{ZONE_ID}/dns_records/{RECORD_ID}"
    rec = http("GET", base)["result"]
    cf_ip = rec["content"]
    name = RECORD_NAME or rec["name"]
    now = time.strftime(TS_FMT)
    if actual == cf_ip:
        print(f"[{now}] OK: {name} = {cf_ip} (no change)")
        return 0
    print(f"[{now}] CHANGE: {cf_ip} -> {actual}, updating CF...")
    r = http("PUT", base, {
        "type": "A", "name": name, "content": actual, "ttl": 300, "proxied": False
    })
    if r.get("success"):
        print(f"  updated: {name} -> {actual}")
        return 0
    print(f"  ERROR: {r.get('errors')}")
    return 1


if __name__ == "__main__":
    sys.exit(main())
