import re


def homepage_count(response):
    assert response.status_code == 200
    counts = re.findall(r'data-testid="visit-count"[^>]*>\s*(\d+)\s*</', response.get_data(as_text=True))
    assert len(counts) == 1
    return int(counts[0])


def test_index_increments_count(client, redis_client):
    first = client.get("/")
    assert homepage_count(first) == 1
    assert redis_client.get("visits") == b"1"

    second = client.get("/")
    assert homepage_count(second) == 2
    assert redis_client.get("visits") == b"2"


def test_healthz_does_not_increment(client, redis_client):
    redis_client.set("visits", 7)
    health = client.get("/healthz")
    assert health.status_code == 200
    assert health.get_data(as_text=True) == "ok"

    assert redis_client.get("visits") == b"7"
    assert homepage_count(client.get("/")) == 8


def test_healthz_returns_503_when_redis_unavailable(unavailable_app):
    response = unavailable_app.test_client().get("/healthz")
    assert response.status_code == 503
    assert response.get_data(as_text=True) == "unavailable"
