#!/bin/sh
set -eu

secret=/run/jenkins-agent-auth/docker-linux.secret
until [ -s "$secret" ]; do
    sleep 2
done

export JENKINS_SECRET="$(cat "$secret")"
exec /usr/local/bin/jenkins-agent "$@"
