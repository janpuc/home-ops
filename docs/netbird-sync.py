#!/usr/bin/env python3
"""Idempotently sync NetBird groups, Home LAN network/resources/routers,
HA exit node, split DNS, and deny-by-default zero-trust ACLs.

Ports network/plans/tailscale-policy-phaseF.hujson 1:1 into NetBird.

Usage:
  NETBIRD_TOKEN=<pat> python3 docs/netbird-sync.py [--url https://vpn.janpuc.com:8443]
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import urllib.error
import urllib.request
from typing import Any


class NetBirdAPI:
    def __init__(self, base_url: str, token: str) -> None:
        self.base_url = base_url.rstrip("/")
        self.token = token

    def req(self, method: str, path: str, body: dict[str, Any] | None = None) -> Any:
        url = f"{self.base_url}/api{path}"
        data = json.dumps(body).encode("utf-8") if body is not None else None
        headers = {
            "Authorization": f"Token {self.token}",
            "Accept": "application/json",
        }
        if data is not None:
            headers["Content-Type"] = "application/json"
        request = urllib.request.Request(url, data=data, headers=headers, method=method)
        try:
            with urllib.request.urlopen(request, timeout=20) as resp:
                raw = resp.read().decode("utf-8")
                return json.loads(raw) if raw else None
        except urllib.error.HTTPError as exc:
            detail = exc.read().decode("utf-8", errors="replace")
            raise RuntimeError(f"{method} {path} -> HTTP {exc.code}: {detail}") from exc


PEER_GROUPS = [
    "ID-Admin",
    "ID-Users",
    "routers",
    "agents",
    "work",
    "rex",
    "faberops",
    "family",
]

RESOURCE_GROUPS = [
    "res-lan-all",
    "res-k8s-api",
    "res-envoy-internal",
    "res-envoy-external",
    "res-k8s-nodes",
    "res-udr",
    "res-hass",
    "res-proxmox",
    "res-bigmouth",
    "res-lan-ssh",
]

HOME_LAN_RESOURCES = [
    ("lan-default", "192.168.69.0/24", ["res-lan-all"]),
    ("lan-iot", "192.168.70.0/24", ["res-lan-all"]),
    ("k8s-api", "192.168.69.50/32", ["res-k8s-api"]),
    ("envoy-internal", "192.168.69.55/32", ["res-envoy-internal"]),
    ("envoy-external", "192.168.69.54/32", ["res-envoy-external"]),
    ("k8s-0", "192.168.69.20/32", ["res-k8s-nodes"]),
    ("k8s-1", "192.168.69.21/32", ["res-k8s-nodes"]),
    ("k8s-2", "192.168.69.22/32", ["res-k8s-nodes"]),
    ("k8s-3", "192.168.69.23/32", ["res-k8s-nodes"]),
    ("k8s-4", "192.168.69.24/32", ["res-k8s-nodes"]),
    ("udr", "192.168.69.1/32", ["res-udr"]),
    ("hass", "192.168.69.91/32", ["res-hass"]),
    ("proxmox-bob", "192.168.69.131/32", ["res-proxmox"]),
    ("proxmox-p520", "192.168.69.10/32", ["res-proxmox"]),
    ("bigmouth", "192.168.69.15/32", ["res-bigmouth"]),
    ("bc250", "192.168.69.250/32", ["res-lan-ssh"]),
    ("steamdeck-lan", "192.168.69.140/32", ["res-lan-ssh"]),
    ("ts-router", "192.168.69.72/32", ["res-lan-ssh"]),
    ("nb-router-lan", "192.168.69.73/32", ["res-lan-ssh"]),
    ("nb-router-2-lan", "192.168.69.74/32", ["res-lan-ssh"]),
]

SPLIT_DNS_DOMAINS = [
    "janpuc.com",
    "internal",
    "69.168.192.in-addr.arpa",
    "70.168.192.in-addr.arpa",
]


def ensure_groups(api: NetBirdAPI) -> dict[str, str]:
    existing = api.req("GET", "/groups") or []
    by_lower = {g["name"].lower(): g for g in existing}
    ids: dict[str, str] = {}

    if "all" not in by_lower:
        raise RuntimeError("Built-in 'All' group not found in NetBird")
    ids["All"] = by_lower["all"]["id"]

    for name in PEER_GROUPS + RESOURCE_GROUPS:
        hit = by_lower.get(name.lower())
        if hit:
            ids[name] = hit["id"]
            print(f"[group] exists: {name} -> {hit['name']} ({hit['id']})")
        else:
            created = api.req("POST", "/groups", {"name": name})
            ids[name] = created["id"]
            print(f"[group] created: {name} ({created['id']})")

    return ids


def find_router_peers(api: NetBirdAPI) -> tuple[dict[str, Any], dict[str, Any]]:
    peers = api.req("GET", "/peers") or []
    by_name = {p["name"]: p for p in peers}
    missing = [n for n in ("nb-router", "nb-router-2") if n not in by_name]
    if missing:
        found = sorted(by_name.keys())
        raise RuntimeError(f"Missing router peers {missing}. Found peers: {found}")
    return by_name["nb-router"], by_name["nb-router-2"]


def ensure_home_lan(
    api: NetBirdAPI,
    groups: dict[str, str],
    primary: dict[str, Any],
    backup: dict[str, Any],
    masquerade: bool,
) -> str:
    networks = api.req("GET", "/networks") or []
    net = next((n for n in networks if n["name"] == "Home LAN"), None)
    if net:
        net_id = net["id"]
        print(f"[network] exists: Home LAN ({net_id})")
    else:
        net = api.req(
            "POST",
            "/networks",
            {"name": "Home LAN", "description": "Home LAN (192.168.69.0/24 and VLAN 70 IoT)"},
        )
        net_id = net["id"]
        print(f"[network] created: Home LAN ({net_id})")

    existing_routers = api.req("GET", f"/networks/{net_id}/routers") or []
    by_peer = {r.get("peer"): r for r in existing_routers}
    for peer, metric in ((primary, 100), (backup, 200)):
        payload = {
            "peer": peer["id"],
            "metric": metric,
            "masquerade": masquerade,
            "enabled": True,
        }
        cur = by_peer.get(peer["id"])
        if cur:
            api.req("PUT", f"/networks/{net_id}/routers/{cur['id']}", payload)
            print(f"[router] updated: {peer['name']} metric={metric} masquerade={masquerade}")
        else:
            api.req("POST", f"/networks/{net_id}/routers", payload)
            print(f"[router] added: {peer['name']} metric={metric} masquerade={masquerade}")

    existing_resources = api.req("GET", f"/networks/{net_id}/resources") or []
    res_by_name = {r["name"]: r for r in existing_resources}
    for name, address, res_groups in HOME_LAN_RESOURCES:
        payload = {
            "name": name,
            "description": f"{name} ({address})",
            "address": address,
            "enabled": True,
            "groups": [groups[g] for g in res_groups],
        }
        cur = res_by_name.get(name)
        if cur:
            api.req("PUT", f"/networks/{net_id}/resources/{cur['id']}", payload)
            print(f"[resource] updated: {name} -> {address}")
        else:
            api.req("POST", f"/networks/{net_id}/resources", payload)
            print(f"[resource] created: {name} -> {address}")

    return net_id


def ensure_exit_node(
    api: NetBirdAPI, primary: dict[str, Any], backup: dict[str, Any]
) -> str:
    nodes = api.req("GET", "/exit-nodes") or []
    payload = {
        "name": "Home Exit",
        "description": "HA home internet egress via nb-router (metric 100) and nb-router-2 (metric 200)",
        "enabled": True,
        "auto_apply": False,
        "peers": [
            {"peer_id": primary["id"], "metric": 100, "enabled": True},
            {"peer_id": backup["id"], "metric": 200, "enabled": True},
        ],
    }
    cur = next((n for n in nodes if n["name"] == "Home Exit"), None)
    if cur:
        api.req("PUT", f"/exit-nodes/{cur['id']}", payload)
        print(f"[exit-node] updated: Home Exit ({cur['id']})")
        return cur["id"]
    created = api.req("POST", "/exit-nodes", payload)
    print(f"[exit-node] created: Home Exit ({created['id']})")
    return created["id"]


def ensure_split_dns(api: NetBirdAPI, groups: dict[str, str]) -> None:
    ns_groups = api.req("GET", "/dns/nameservers") or []
    payload = {
        "name": "Home Split DNS",
        "description": "UDR dnsmasq split DNS for internal and janpuc.com zones",
        "nameservers": [{"ip": "192.168.69.1", "ns_type": "udp", "port": 53}],
        "enabled": True,
        "groups": [
            groups["ID-Admin"],
            groups["ID-Users"],
            groups["agents"],
            groups["work"],
            groups["family"],
        ],
        "primary": False,
        "domains": SPLIT_DNS_DOMAINS,
        "search_domains_enabled": False,
    }
    cur = next((n for n in ns_groups if n["name"] == "Home Split DNS"), None)
    if cur:
        api.req("PUT", f"/dns/nameservers/{cur['id']}", payload)
        print(f"[dns] updated: Home Split DNS ({cur['id']})")
    else:
        created = api.req("POST", "/dns/nameservers", payload)
        print(f"[dns] created: Home Split DNS ({created['id']})")


def build_policies(groups: dict[str, str], exit_node_id: str) -> list[dict[str, Any]]:
    def policy(
        name: str,
        desc: str,
        src: list[str],
        proto: str,
        dst: list[str] | None = None,
        ports: list[str] | None = None,
        dst_resource: dict[str, str] | None = None,
    ) -> dict[str, Any]:
        rule: dict[str, Any] = {
            "name": name,
            "description": desc,
            "enabled": True,
            "action": "accept",
            "bidirectional": False,
            "protocol": proto,
            "sources": [groups[s] for s in src],
        }
        if dst is not None:
            rule["destinations"] = [groups[d] for d in dst]
        if dst_resource is not None:
            rule["destinationResource"] = dst_resource
        if ports is not None:
            rule["ports"] = ports
        return {
            "name": name,
            "description": desc,
            "enabled": True,
            "source_posture_checks": [],
            "rules": [rule],
        }

    return [
        policy("jan-admin-all-peers", "Jan admin devices to all peers", ["ID-Admin"], "all", dst=["All"]),
        policy("jan-admin-home-lan", "Jan admin devices to Home LAN and VLAN 70", ["ID-Admin"], "all", dst=["res-lan-all"]),
        policy(
            "jan-admin-home-exit",
            "Jan admin devices to Home Exit node",
            ["ID-Admin"],
            "all",
            dst_resource={"id": exit_node_id, "type": "exit_node"},
        ),
        policy("work-to-agents", "Work Mac (sisyphus) to agents SSH and Rex", ["work"], "tcp", dst=["agents"], ports=["22", "7297"]),
        policy("rex-to-agents", "Rex nodes to agents Rex port only", ["rex"], "tcp", dst=["agents"], ports=["7297"]),
        policy("agents-to-macs", "Agents SSH dispatch to Jan and work Macs", ["agents"], "tcp", dst=["ID-Admin", "work"], ports=["22"]),
        policy("agents-to-udr-udp", "Agents DNS UDP to UDR", ["agents"], "udp", dst=["res-udr"], ports=["53"]),
        policy("agents-to-udr-tcp", "Agents DNS/SSH/HTTPS to UDR", ["agents"], "tcp", dst=["res-udr"], ports=["22", "53", "443"]),
        policy("agents-to-hass", "Agents to Home Assistant", ["agents"], "tcp", dst=["res-hass"], ports=["8123"]),
        policy("agents-to-proxmox", "Agents to Proxmox hosts", ["agents"], "tcp", dst=["res-proxmox"], ports=["22", "8006"]),
        policy("agents-to-k8s-api", "Agents to Kubernetes API VIP", ["agents"], "tcp", dst=["res-k8s-api"], ports=["6443"]),
        policy("agents-to-k8s-nodes", "Agents to Talos API on k8s-0..4", ["agents"], "tcp", dst=["res-k8s-nodes"], ports=["50000"]),
        policy("agents-to-envoy", "Agents to envoy-internal and envoy-external", ["agents"], "tcp", dst=["res-envoy-internal", "res-envoy-external"], ports=["443"]),
        policy("agents-to-bigmouth", "Agents to BigMouth SFTP backup and TrueNAS API", ["agents"], "tcp", dst=["res-bigmouth"], ports=["22", "443"]),
        policy("agents-to-lan-ssh", "Agents SSH to bc250, steamdeck, and routers", ["agents"], "tcp", dst=["res-lan-ssh", "routers"], ports=["22"]),
        policy("agents-to-faberops", "Temporary Phase E/F exception: agents SSH to faberops", ["agents"], "tcp", dst=["faberops"], ports=["22"]),
        policy("faberops-to-k8s-api", "Faberops read-only access to Kubernetes API VIP", ["faberops"], "tcp", dst=["res-k8s-api"], ports=["6443"]),
        policy("faberops-to-envoy-internal", "Faberops access to envoy-internal", ["faberops"], "tcp", dst=["res-envoy-internal"], ports=["443"]),
    ]


def ensure_policies(api: NetBirdAPI, groups: dict[str, str], exit_node_id: str) -> None:
    existing = api.req("GET", "/policies") or []
    by_name = {p["name"]: p for p in existing}

    for desired in build_policies(groups, exit_node_id):
        cur = by_name.get(desired["name"])
        if cur:
            api.req("PUT", f"/policies/{cur['id']}", desired)
            print(f"[policy] updated: {desired['name']}")
        else:
            api.req("POST", "/policies", desired)
            print(f"[policy] created: {desired['name']}")

    default_pol = by_name.get("Default")
    if default_pol:
        api.req("DELETE", f"/policies/{default_pol['id']}")
        print(f"[policy] DELETED default allow-all policy ({default_pol['id']})")


def mint_setup_key(api: NetBirdAPI, name: str, group_name: str) -> None:
    existing = api.req("GET", "/groups") or []
    hit = next((g for g in existing if g["name"].lower() == group_name.lower()), None)
    if not hit:
        raise RuntimeError(f"Group '{group_name}' not found")
    payload = {
        "name": f"{name}-{group_name}",
        "type": "one-off",
        "expires_in": 86400,
        "auto_groups": [hit["id"]],
        "usage_limit": 1,
        "ephemeral": False,
        "allow_extra_dns_labels": False,
    }
    created = api.req("POST", "/setup-keys", payload)
    print(f"GROUP={hit['name']} EXPIRES={created.get('expires')} KEY={created['key']}")


def main() -> int:
    parser = argparse.ArgumentParser(description="Sync NetBird zero-trust topology and ACLs")
    parser.add_argument("--url", default="https://vpn.janpuc.com:8443", help="NetBird management base URL")
    parser.add_argument(
        "--no-masquerade",
        action="store_true",
        help="Disable masquerade on routing peers (use only after UDR 100.64.0.0/10 route points to nb-router)",
    )
    parser.add_argument(
        "--mint-key",
        nargs=2,
        metavar=("NAME", "GROUP"),
        help="Mint a single-use 24h setup key auto-assigned to GROUP and exit",
    )
    args = parser.parse_args()

    token = os.environ.get("NETBIRD_TOKEN", "").strip()
    if not token:
        print("ERROR: set NETBIRD_TOKEN to a NetBird Personal Access Token", file=sys.stderr)
        return 1

    api = NetBirdAPI(args.url, token)
    if args.mint_key:
        mint_setup_key(api, args.mint_key[0], args.mint_key[1])
        return 0

    groups = ensure_groups(api)
    primary, backup = find_router_peers(api)
    ensure_home_lan(api, groups, primary, backup, masquerade=not args.no_masquerade)
    exit_node_id = ensure_exit_node(api, primary, backup)
    ensure_split_dns(api, groups)
    ensure_policies(api, groups, exit_node_id)
    print("\nDone: Home LAN, HA Exit Node, Split DNS, and 18 deny-by-default policies synced.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
