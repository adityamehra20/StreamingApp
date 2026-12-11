#!/usr/bin/env bash
# Runs ON the Jenkins EC2 instance as root (sent by configure-jenkins.sh through AWS Systems Manager).
# Replaces the manual setup wizard:
#   - installs the plugins the Jenkinsfile needs (the "suggested plugins" subset it uses)
#   - keeps the "admin" user created by Jenkins (password = initialAdminPassword; change it after login)
#   - sets the Jenkins URL and creates the pipeline job "streamingapp" (Pipeline script from SCM)
#
#   jenkins-bootstrap.sh <git-repo-url> <branch> <jenkins-url>

set -euo pipefail
REPO_URL="$1"
BRANCH="$2"
JENKINS_URL="$3"
JH=/var/lib/jenkins
PIM_VERSION=2.17.0
PLUGINS="workflow-aggregator git github pipeline-stage-view pipeline-graph-view credentials-binding timestamper ws-cleanup"

echo "Waiting for the user-data installation to finish"
for _ in $(seq 1 90); do
  if [ -f /var/lib/cloud/instance/boot-finished ] && [ -f "$JH/secrets/initialAdminPassword" ] && command -v helm >/dev/null; then
    break
  fi
  sleep 10
done
[ -f "$JH/secrets/initialAdminPassword" ] || { echo "Jenkins is not installed yet - see /var/log/cloud-init-output.log"; exit 1; }
# Completing the setup wizard can delete initialAdminPassword; keep a root-only copy of the admin password
[ -f /root/jenkins-admin-password ] || install -m 600 "$JH/secrets/initialAdminPassword" /root/jenkins-admin-password

curl -fsSL -o /opt/jenkins-plugin-manager.jar \
  "https://github.com/jenkinsci/plugin-installation-manager-tool/releases/download/${PIM_VERSION}/jenkins-plugin-manager-${PIM_VERSION}.jar"
# shellcheck disable=SC2086
java -jar /opt/jenkins-plugin-manager.jar --war /usr/share/java/jenkins.war \
  --plugin-download-directory "$JH/plugins" --plugins $PLUGINS
chown -R jenkins:jenkins "$JH/plugins"

REPO_WEB="${REPO_URL%.git}/"
install -d -o jenkins -g jenkins "$JH/init.groovy.d"
cat > "$JH/init.groovy.d/10-streamingapp.groovy" <<GROOVY
import jenkins.model.Jenkins
import jenkins.model.JenkinsLocationConfiguration
import jenkins.install.InstallState
import hudson.plugins.git.BranchSpec
import hudson.plugins.git.GitSCM
import org.jenkinsci.plugins.workflow.job.WorkflowJob
import org.jenkinsci.plugins.workflow.cps.CpsScmFlowDefinition
import com.coravy.hudson.plugins.github.GithubProjectProperty

def jenkins = Jenkins.get()
if (!jenkins.installState.isSetupComplete()) {
    jenkins.setInstallState(InstallState.INITIAL_SETUP_COMPLETED)
}
def location = JenkinsLocationConfiguration.get()
location.setUrl('${JENKINS_URL}')
location.save()

if (jenkins.getItem('streamingapp') == null) {
    def job = jenkins.createProject(WorkflowJob, 'streamingapp')
    job.setDescription('StreamingApp CI/CD - build, test, push to Amazon ECR, deploy to Amazon EKS (Jenkinsfile in the repository)')
    def scm = new GitSCM(GitSCM.createRepoList('${REPO_URL}', null), [new BranchSpec('*/${BRANCH}')], null, null, [])
    def definition = new CpsScmFlowDefinition(scm, 'Jenkinsfile')
    definition.setLightweight(true)
    job.setDefinition(definition)
    job.addProperty(new GithubProjectProperty('${REPO_WEB}'))
    // Start at 10 so pipeline image tags (1.0.<build>) never overwrite the hand-pushed 1.0.0 / 1.0.1
    job.updateNextBuildNumber(10)
    job.save()
}
jenkins.save()
GROOVY
chown jenkins:jenkins "$JH/init.groovy.d/10-streamingapp.groovy"

systemctl restart jenkins
echo "Waiting for Jenkins to come back"
for _ in $(seq 1 60); do
  code="$(curl -s -o /dev/null -w '%{http_code}' http://localhost:8080/login || true)"
  [ "$code" = "200" ] && break
  sleep 5
done
[ "$code" = "200" ] || { echo "Jenkins did not start - journalctl -u jenkins"; exit 1; }
sleep 10
[ -f "$JH/jobs/streamingapp/config.xml" ] || { echo "Pipeline job was not created - check journalctl -u jenkins"; exit 1; }
echo "Jenkins version: $(java -jar /usr/share/java/jenkins.war --version)"
echo "Plugins installed: $(ls "$JH"/plugins/*.jpi | wc -l)"
echo "Pipeline job 'streamingapp' -> $REPO_URL ($BRANCH)"
echo "BOOTSTRAP OK"
