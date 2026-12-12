def test_index_increments_count(client):
    first = client.get("/")
    assert first.status_code == 200
    assert "999" in first.get_data(as_text=True)

    second = client.get("/")
    assert second.status_code == 200
    assert "2" in second.get_data(as_text=True)


def test_healthz_does_not_increment(client):
    health = client.get("/healthz")
    assert health.status_code == 200
    assert health.get_data(as_text=True) == "ok"

    page = client.get("/")
    assert "1" in page.get_data(as_text=True)


def test_healthz_returns_503_when_redis_unavailable(unavailable_app):
    response = unavailable_app.test_client().get("/healthz")
    assert response.status_code == 503
