pipeline {
    agent { label 'docker-linux' }

    options {
        skipDefaultCheckout()
        disableConcurrentBuilds()
        timestamps()
        timeout(time: 30, unit: 'MINUTES')
    }

    stages {
        stage('Checkout') {
            steps {
                deleteDir()
                checkout scm
                script {
                    env.IMAGE_REF = "visit-counter:${sh(script: 'git rev-parse HEAD', returnStdout: true).trim()}"
                }
            }
        }

        stage('Test') {
            steps {
                sh '''
                    mkdir -p reports
                    python3 -m venv .ci-venv
                    .ci-venv/bin/python -m pip install -r requirements-dev.txt
                    .ci-venv/bin/python -m pytest --junitxml=reports/pytest.xml
                '''
            }
            post {
                always {
                    junit testResults: 'reports/pytest.xml', allowEmptyResults: true
                }
            }
        }

        stage('Build image') {
            steps {
                sh 'docker build --tag "$IMAGE_REF" .'
                echo "Built ${env.IMAGE_REF}"
            }
        }

        stage('Deploy') {
            when {
                branch pattern: 'main', comparator: 'EQUALS'
            }
            steps {
                sh 'bash scripts/deploy.sh "$IMAGE_REF"'
            }
        }
    }
}
