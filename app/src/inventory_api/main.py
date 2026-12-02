"""Lightweight REST API used to demonstrate the CI/CD -> Trivy -> GitOps flow."""

import os
import platform
import threading
import time

from fastapi import FastAPI, HTTPException, status
from pydantic import BaseModel, Field

from . import __version__

APP_ENV = os.getenv("APP_ENV", "local")
IMAGE_TAG = os.getenv("IMAGE_TAG", "dev")
START_TIME = time.time()

app = FastAPI(
    title="Inventory API",
    version=__version__,
    description="Demo microservice deployed with Terraform, Helm and ArgoCD.",
)


class ItemIn(BaseModel):
    name: str = Field(..., min_length=1, max_length=64)
    quantity: int = Field(0, ge=0, le=1_000_000)


class Item(ItemIn):
    id: int


class _Store:
    """Thread-safe in-memory store (keeps the demo dependency-free)."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._items: dict[int, Item] = {}
        self._next_id = 1

    def all(self) -> list[Item]:
        with self._lock:
            return list(self._items.values())

    def add(self, data: ItemIn) -> Item:
        with self._lock:
            item = Item(id=self._next_id, **data.model_dump())
            self._items[item.id] = item
            self._next_id += 1
            return item

    def get(self, item_id: int) -> Item | None:
        with self._lock:
            return self._items.get(item_id)

    def delete(self, item_id: int) -> bool:
        with self._lock:
            return self._items.pop(item_id, None) is not None

    def reset(self) -> None:
        with self._lock:
            self._items.clear()
            self._next_id = 1


store = _Store()


@app.get("/healthz", tags=["probes"])
def liveness() -> dict:
    """Liveness probe: the process is up."""
    return {"status": "ok"}


@app.get("/readyz", tags=["probes"])
def readiness() -> dict:
    """Readiness probe: the service can accept traffic."""
    return {"status": "ready"}


@app.get("/version", tags=["meta"])
def version() -> dict:
    return {
        "app": "inventory-api",
        "version": __version__,
        "image_tag": IMAGE_TAG,
        "environment": APP_ENV,
        "python": platform.python_version(),
        "uptime_seconds": round(time.time() - START_TIME, 1),
    }


@app.get("/api/v1/items", response_model=list[Item], tags=["items"])
def list_items() -> list[Item]:
    return store.all()


@app.post(
    "/api/v1/items",
    response_model=Item,
    status_code=status.HTTP_201_CREATED,
    tags=["items"],
)
def create_item(payload: ItemIn) -> Item:
    return store.add(payload)


@app.get("/api/v1/items/{item_id}", response_model=Item, tags=["items"])
def get_item(item_id: int) -> Item:
    item = store.get(item_id)
    if item is None:
        raise HTTPException(status_code=404, detail="item not found")
    return item


@app.delete(
    "/api/v1/items/{item_id}",
    status_code=status.HTTP_204_NO_CONTENT,
    tags=["items"],
)
def delete_item(item_id: int) -> None:
    if not store.delete(item_id):
        raise HTTPException(status_code=404, detail="item not found")


@app.get("/api/v1/stats", tags=["items"])
def stats() -> dict:
    """Aggregated inventory figures (added in 1.2.0)."""
    items = store.all()
    return {"items": len(items), "total_quantity": sum(i.quantity for i in items)}
