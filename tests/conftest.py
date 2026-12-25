import fakeredis
import pytest

from app import create_app


class UnavailableRedis:
    def ping(self):
        import redis

        raise redis.exceptions.ConnectionError("redis is down")


@pytest.fixture
def redis_client():
    client = fakeredis.FakeStrictRedis()
    yield client
    client.flushall()


@pytest.fixture
def app(redis_client):
    return create_app(redis_client=redis_client)


@pytest.fixture
def client(app):
    return app.test_client()


@pytest.fixture
def unavailable_app():
    return create_app(redis_client=UnavailableRedis())
