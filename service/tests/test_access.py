"""Intent (captain, SCS-3 processing-service): the service is "reachable only from
the learner's own devices, at home or through a private link such as Tailscale".

Each address below is a real kind of peer: loopback for the same machine, a
home router's LAN range, Tailscale's 100.64.0.0/10 and its fd7a:115c:a1e0::
IPv6 range, and public addresses that must be refused.
"""
import pytest
from fastapi.testclient import TestClient

from shadowing_service.access import is_private_peer, token_ok
from shadowing_service.api import create_app

TOKEN = "a-long-secret-token-1234"


@pytest.mark.parametrize("host", [
    "127.0.0.1", "::1", "192.168.1.20", "10.0.0.7", "172.20.3.4",
    "100.101.102.103", "fd7a:115c:a1e0::1234", "::ffff:192.168.1.20",
])
def test_private_peers_are_allowed(host):
    assert is_private_peer(host)


@pytest.mark.parametrize("host", [
    "8.8.8.8", "93.184.216.34", "100.128.0.1", "2606:4700::1111",
    "::ffff:8.8.8.8", "not-an-address", "", None,
])
def test_public_or_unparseable_peers_are_refused(host):
    assert not is_private_peer(host)


def test_token_must_match_exactly():
    assert token_ok(TOKEN, TOKEN)
    assert not token_ok(TOKEN[:-1], TOKEN)
    assert not token_ok("", TOKEN)
    assert not token_ok(None, TOKEN)


def make_client(tmp_path, peer):
    app = create_app(tmp_path, TOKEN, catalog=[])
    return TestClient(app, client=(peer, 50000))


def test_missing_and_wrong_token_get_401(tmp_path):
    client = make_client(tmp_path, "192.168.1.20")
    assert client.get("/packs").status_code == 401
    wrong = {"Authorization": "Bearer nope"}
    assert client.get("/packs", headers=wrong).status_code == 401


def test_right_token_from_lan_and_tailscale_works(tmp_path):
    good = {"Authorization": f"Bearer {TOKEN}"}
    for peer in ("192.168.1.20", "100.101.102.103", "127.0.0.1"):
        assert make_client(tmp_path, peer).get("/packs", headers=good).status_code == 200


def test_public_peer_with_right_token_gets_403(tmp_path):
    good = {"Authorization": f"Bearer {TOKEN}"}
    assert make_client(tmp_path, "8.8.8.8").get("/packs", headers=good).status_code == 403


def test_forwarding_header_cannot_make_a_public_peer_private(tmp_path):
    headers = {"Authorization": f"Bearer {TOKEN}",
               "X-Forwarded-For": "192.168.1.20", "X-Real-IP": "192.168.1.20"}
    resp = make_client(tmp_path, "8.8.8.8").get("/packs", headers=headers)
    assert resp.status_code == 403


def test_service_will_not_start_without_a_token(tmp_path):
    with pytest.raises(ValueError):
        create_app(tmp_path, "", catalog=[])
