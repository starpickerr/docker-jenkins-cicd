FROM jenkins/jenkins:lts-jdk21

USER root
RUN install -d -m 0700 -o jenkins -g jenkins /run/jenkins-agent-auth

USER jenkins
RUN jenkins-plugin-cli --plugins configuration-as-code github-branch-source job-dsl junit timestamper workflow-aggregator

COPY jenkins.yaml /usr/share/jenkins/jenkins.yaml
COPY publish-agent-secret.groovy /usr/share/jenkins/ref/init.groovy.d/publish-agent-secret.groovy
