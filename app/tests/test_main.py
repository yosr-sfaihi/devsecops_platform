import pytest
from fastapi.testclient import TestClient

from inventory_api.main import app, store

client = TestClient(app)


@pytest.fixture(autouse=True)
def _reset_store():
    store.reset()
    yield
    store.reset()


def test_liveness():
    r = client.get("/healthz")
    assert r.status_code == 200
    assert r.json() == {"status": "ok"}


def test_readiness():
    assert client.get("/readyz").json()["status"] == "ready"


def test_version_exposes_metadata():
    body = client.get("/version").json()
    assert body["app"] == "inventory-api"
    assert {"version", "image_tag", "environment"} <= body.keys()


def test_create_list_get_delete_item():
    r = client.post("/api/v1/items", json={"name": "keyboard", "quantity": 3})
    assert r.status_code == 201
    item = r.json()
    assert item == {"id": 1, "name": "keyboard", "quantity": 3}

    assert client.get("/api/v1/items").json() == [item]
    assert client.get("/api/v1/items/1").json() == item

    assert client.delete("/api/v1/items/1").status_code == 204
    assert client.get("/api/v1/items/1").status_code == 404


@pytest.mark.parametrize(
    "payload",
    [{"name": "", "quantity": 1}, {"name": "x", "quantity": -1}, {"quantity": 1}],
)
def test_validation_rejects_bad_payloads(payload):
    assert client.post("/api/v1/items", json=payload).status_code == 422


def test_delete_unknown_item_returns_404():
    assert client.delete("/api/v1/items/999").status_code == 404


def test_stats_aggregates_inventory():
    client.post("/api/v1/items", json={"name": "a", "quantity": 2})
    client.post("/api/v1/items", json={"name": "b", "quantity": 5})
    assert client.get("/api/v1/stats").json() == {"items": 2, "total_quantity": 7}
