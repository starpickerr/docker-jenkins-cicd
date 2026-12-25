import os

import redis
from flask import Flask, render_template

VISITS_KEY = "visits"
REDIS_TIMEOUT = 2


def create_app(redis_client=None):
    app = Flask(__name__)

    if redis_client is None:
        redis_client = redis.from_url(
            os.environ.get("REDIS_URL", "redis://localhost:6379/0"),
            socket_connect_timeout=REDIS_TIMEOUT,
            socket_timeout=REDIS_TIMEOUT,
        )
    app.extensions["redis"] = redis_client

    @app.get("/")
    def index():
        count = app.extensions["redis"].incr(VISITS_KEY)
        return render_template("index.html", count=count)

    @app.get("/healthz")
    def healthz():
        try:
            app.extensions["redis"].ping()
        except redis.exceptions.RedisError:
            return "unavailable", 503
        return "ok", 200

    return app
