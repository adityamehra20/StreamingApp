// StreamingApp CI/CD pipeline
//
// Builds the five images, validates them, publishes them to Amazon ECR (and optionally Docker Hub),
// validates the Helm chart and - only when requested - deploys to Amazon EKS and verifies the result.
//
// Triggers on every push to GitHub (webhook: <jenkins-url>/github-webhook/) with SCM polling as fallback.
// No credential is stored in this file:
//   * AWS      - IAM role of the Jenkins EC2 instance (leave AWS_CREDENTIALS_ID empty), or a
//                "Username with password" credential holding an access key id / secret access key
//   * DockerHub- "Username with password" credential (Docker Hub user / access token)
// Setup instructions: docs/jenkins-setup.md

// Runs the body with AWS credentials from the Jenkins store, or with the instance role when none is configured
def withAws(Closure body) {
    def credentialsId = params.AWS_CREDENTIALS_ID?.trim()
    if (credentialsId) {
        withCredentials([usernamePassword(credentialsId: credentialsId,
                                          usernameVariable: 'AWS_ACCESS_KEY_ID',
                                          passwordVariable: 'AWS_SECRET_ACCESS_KEY')]) {
            body()
        }
    } else {
        body()
    }
}

pipeline {
    agent any

    options {
        buildDiscarder(logRotator(numToKeepStr: '15'))
        disableConcurrentBuilds()
        timeout(time: 60, unit: 'MINUTES')
        skipDefaultCheckout(true)
    }

    triggers {
        githubPush()
        pollSCM('H/5 * * * *')
    }

    parameters {
        string(name: 'IMAGE_TAG', defaultValue: '', description: 'Image version. Empty = 1.0.<build number>')
        string(name: 'AWS_REGION', defaultValue: 'ap-south-1', description: 'AWS region of ECR and EKS')
        string(name: 'CLUSTER_NAME', defaultValue: 'streamingapp-eks', description: 'EKS cluster name')
        booleanParam(name: 'RUN_STACK_TEST', defaultValue: true, description: 'Start the images behind a local gateway and run the smoke test')
        booleanParam(name: 'PUSH_TO_ECR', defaultValue: true, description: 'Publish the images to Amazon ECR')
        booleanParam(name: 'PUSH_TO_DOCKERHUB', defaultValue: false, description: 'Also publish the images to Docker Hub')
        booleanParam(name: 'DEPLOY_TO_EKS', defaultValue: false, description: 'Deploy this version to the EKS cluster with Helm')
        booleanParam(name: 'NOTIFY', defaultValue: true, description: 'Publish the result to the SNS deployment topics (optional ChatOps)')
        string(name: 'AWS_CREDENTIALS_ID', defaultValue: '', description: 'Jenkins credential with AWS keys. Empty = IAM role of the Jenkins instance')
        string(name: 'DOCKERHUB_CREDENTIALS_ID', defaultValue: 'dockerhub-credentials', description: 'Jenkins credential with the Docker Hub user and access token')
    }

    environment {
        IMAGE_TAG            = "${params.IMAGE_TAG?.trim() ? params.IMAGE_TAG.trim() : '1.0.' + env.BUILD_NUMBER}"
        AWS_REGION           = "${params.AWS_REGION}"
        AWS_DEFAULT_REGION   = "${params.AWS_REGION}"
        CLUSTER_NAME         = "${params.CLUSTER_NAME}"
        IMAGE_SOURCE         = 'ecr'
        // The scripts read their defaults from this file; values set here take precedence
        PROJECT_ENV_FILE     = 'config/project.env.example'
        // Isolate this build's test stack from other jobs on the same Jenkins node
        COMPOSE_PROJECT_NAME = "streamingapp-ci-${env.BUILD_NUMBER}"
        GATEWAY_PORT         = '18080'
        KUBECONFIG           = "${env.WORKSPACE}/.kube/config"
        ASSUME_YES           = '1'
    }

    stages {
        stage('Checkout') {
            steps {
                checkout scm
                sh 'git log -1 --pretty=format:"commit %h by %an: %s"'
            }
        }

        stage('Validate environment') {
            steps {
                sh '''
                    set -e
                    echo "Image tag for this build: $IMAGE_TAG"
                    for tool in bash git docker curl; do
                        command -v "$tool" >/dev/null || { echo "Missing tool on this Jenkins node: $tool"; exit 1; }
                    done
                    docker info --format 'Docker server {{.ServerVersion}}'
                    docker compose version
                '''
                script {
                    // AWS is only needed for publishing, deploying and notifying. On a node without an
                    // AWS identity (for example a shared Jenkins) the build and validation stages still
                    // run; the AWS stages are skipped and the build is marked UNSTABLE, never green.
                    env.AWS_READY = 'false'
                    if (params.PUSH_TO_ECR || params.DEPLOY_TO_EKS || params.NOTIFY) {
                        withAws {
                            def status = sh(returnStatus: true, script: '''
                                command -v aws >/dev/null || { echo "aws CLI is not installed on this Jenkins node"; exit 1; }
                                aws --version
                                aws sts get-caller-identity --query Arn --output text
                            ''')
                            env.AWS_READY = (status == 0) ? 'true' : 'false'
                        }
                    }
                    if (env.AWS_READY != 'true') {
                        if (params.DEPLOY_TO_EKS) {
                            error('DEPLOY_TO_EKS was requested but this Jenkins node has no usable AWS identity.')
                        }
                        if (params.PUSH_TO_ECR) {
                            unstable('No usable AWS identity on this Jenkins node: the ECR stages are skipped.')
                        }
                    }
                    if (params.DEPLOY_TO_EKS) {
                        sh 'command -v kubectl >/dev/null && command -v helm >/dev/null || { echo "kubectl and helm are required for deployment"; exit 1; }'
                    }
                }
            }
        }

        stage('Code checks') {
            steps {
                sh 'bash scripts/ci-checks.sh'
            }
        }

        stage('Build images') {
            steps {
                sh 'bash scripts/build-images.sh --tag "$IMAGE_TAG"'
            }
        }

        stage('Validate images') {
            steps {
                script {
                    def stackFlag = params.RUN_STACK_TEST ? '' : '--no-stack'
                    sh "bash scripts/test-images.sh --tag \"\$IMAGE_TAG\" ${stackFlag}"
                }
            }
        }

        stage('ECR login') {
            when { expression { params.PUSH_TO_ECR && env.AWS_READY == 'true' } }
            steps {
                script { withAws { sh 'bash scripts/push-ecr.sh --tag "$IMAGE_TAG" --step login' } }
            }
        }

        stage('Tag images') {
            when { expression { params.PUSH_TO_ECR && env.AWS_READY == 'true' } }
            steps {
                script { withAws { sh 'bash scripts/push-ecr.sh --tag "$IMAGE_TAG" --step tag' } }
            }
        }

        stage('Push to ECR') {
            when { expression { params.PUSH_TO_ECR && env.AWS_READY == 'true' } }
            steps {
                script {
                    withAws {
                        sh 'bash scripts/push-ecr.sh --tag "$IMAGE_TAG" --step push'
                        sh 'bash scripts/push-ecr.sh --tag "$IMAGE_TAG" --step verify'
                    }
                }
            }
        }

        stage('Push to Docker Hub') {
            when { expression { params.PUSH_TO_DOCKERHUB } }
            steps {
                withCredentials([usernamePassword(credentialsId: params.DOCKERHUB_CREDENTIALS_ID,
                                                  usernameVariable: 'DOCKERHUB_USER',
                                                  passwordVariable: 'DOCKERHUB_TOKEN')]) {
                    sh 'bash scripts/push-dockerhub.sh --tag "$IMAGE_TAG"'
                }
            }
        }

        stage('Helm lint and template') {
            steps {
                sh 'bash scripts/validate-chart.sh'
            }
        }

        stage('Deploy to EKS') {
            when { expression { params.DEPLOY_TO_EKS } }
            steps {
                script {
                    withAws {
                        sh '''
                            set -e
                            mkdir -p "$(dirname "$KUBECONFIG")"
                            aws eks update-kubeconfig --name "$CLUSTER_NAME" --region "$AWS_REGION" --kubeconfig "$KUBECONFIG"
                            bash scripts/deploy.sh --tag "$IMAGE_TAG"
                        '''
                    }
                }
            }
        }

        stage('Verify deployment') {
            when { expression { params.DEPLOY_TO_EKS } }
            steps {
                script {
                    withAws {
                        sh '''
                            set -e
                            for name in auth streaming admin chat frontend; do
                                kubectl -n streamingapp rollout status "deploy/$name" --timeout=300s
                            done
                            kubectl -n streamingapp get deploy,pods,ingress
                            bash scripts/smoke-test.sh
                        '''
                    }
                }
            }
        }
    }

    post {
        success {
            script {
                if (params.NOTIFY && env.AWS_READY == 'true') {
                    withAws {
                        sh '''
                            bash scripts/notify.sh success \
                              "StreamingApp build #$BUILD_NUMBER succeeded" \
                              "Job: $JOB_NAME  Build: #$BUILD_NUMBER  Image tag: $IMAGE_TAG  Details: $BUILD_URL"
                        '''
                    }
                }
            }
        }
        failure {
            script {
                if (params.NOTIFY && env.AWS_READY == 'true') {
                    withAws {
                        sh '''
                            bash scripts/notify.sh failure \
                              "StreamingApp build #$BUILD_NUMBER FAILED" \
                              "Job: $JOB_NAME  Build: #$BUILD_NUMBER  Image tag: $IMAGE_TAG  Console: ${BUILD_URL}console"
                        '''
                    }
                }
            }
        }
        always {
            sh '''
                docker compose -f docker-compose.gateway.yml down -v --remove-orphans >/dev/null 2>&1 || true
                docker logout >/dev/null 2>&1 || true
                # Free disk space on the Jenkins node: remove this build's local image tags
                for repo in streaming-auth streaming-stream streaming-admin streaming-chat streaming-frontend; do
                    docker image ls --format '{{.Repository}}:{{.Tag}}' | grep -E "(^|/)${repo}:${IMAGE_TAG}\\$" | xargs -r docker image rm >/dev/null 2>&1 || true
                done
                rm -rf .kube .tmp
            '''
        }
    }
}