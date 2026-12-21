"""Who may reach the service: private networks only, with a token.

The service is for the learner's own devices. The source address is the
socket peer, never a forwarding header, which any client could forge. Behind
Docker's port publishing the peer is the Docker gateway, so the real fence is
binding the published port to a private interface (see docker-compose.yml);
this check and the token are the second and third.
"""
from __future__ import annotations

import hmac
from ipaddress import ip_address, ip_network

_TAILSCALE_V4 = ip_network("100.64.0.0/10")  # carrier-grade NAT range Tailscale uses


def is_private_peer(host: str | None) -> bool:
    if not host:
        return False
    try:
        ip = ip_address(host)
    except ValueError:
        return False
    if ip.version == 6 and ip.ipv4_mapped:
        ip = ip.ipv4_mapped
    return bool(
        ip.is_loopback or ip.is_private or ip.is_link_local
        or (ip.version == 4 and ip in _TAILSCALE_V4)
    )


def token_ok(supplied: str | None, expected: str) -> bool:
    return bool(supplied) and hmac.compare_digest(supplied, expected)
