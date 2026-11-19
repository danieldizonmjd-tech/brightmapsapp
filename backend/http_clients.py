"""Shared outbound HTTP clients for provider connection reuse."""
from __future__ import annotations

import httpx

_LIMITS = httpx.Limits(max_connections=20, max_keepalive_connections=10)

google_places_client: httpx.AsyncClient | None = None
google_routes_client: httpx.AsyncClient | None = None
overpass_client: httpx.AsyncClient | None = None
openaq_client: httpx.AsyncClient | None = None
weather_client: httpx.AsyncClient | None = None


async def init_http_clients() -> None:
    global google_places_client, google_routes_client, overpass_client, openaq_client, weather_client
    google_places_client = httpx.AsyncClient(timeout=8.0, limits=_LIMITS)
    google_routes_client = httpx.AsyncClient(timeout=12.0, limits=_LIMITS)
    overpass_client = httpx.AsyncClient(timeout=30.0, limits=_LIMITS)
    openaq_client = httpx.AsyncClient(timeout=10.0, limits=_LIMITS)
    weather_client = httpx.AsyncClient(timeout=10.0, limits=_LIMITS)


async def close_http_clients() -> None:
    clients = [google_places_client, google_routes_client, overpass_client, openaq_client, weather_client]
    for client in clients:
        if client is not None and not client.is_closed:
            await client.aclose()


def get_google_places_client() -> httpx.AsyncClient:
    global google_places_client
    if google_places_client is None or google_places_client.is_closed:
        google_places_client = httpx.AsyncClient(timeout=8.0, limits=_LIMITS)
    return google_places_client


def get_google_routes_client() -> httpx.AsyncClient:
    global google_routes_client
    if google_routes_client is None or google_routes_client.is_closed:
        google_routes_client = httpx.AsyncClient(timeout=12.0, limits=_LIMITS)
    return google_routes_client
