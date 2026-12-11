# Final submission checklist

Work through this list on the day you submit. Tick a box only when you have checked it yourself.

## The system works

- [ ] `kubectl -n streamingapp get pods` shows every pod `1/1 Running`
- [ ] The application opens at the load balancer address in a browser
- [ ] `bash scripts/smoke-test.sh` ends with `Failed checks: 0`
- [ ] Register, log in, upload a video with a thumbnail, play it, and chat between two tabs: all done by hand in the browser
- [ ] `bash scripts/scale-test.sh --mongo` ends with every step `PASS`
- [ ] The Jenkins job on EC2 has a green build that was started by a GitHub push
- [ ] The five images are in ECR and on Docker Hub
- [ ] CloudWatch shows metrics, application logs and the alarms
- [ ] Optional: a ChatOps test message arrived

## The repository tells the truth

- [ ] `docs/test-results.md`: every "Not Executed" that you have now run is replaced by the real result and date; anything that failed is recorded as failed with what you did about it
- [ ] `docs/requirements-traceability.md`: statuses updated
- [ ] `README.md`: the "Current status" table and the test summary are updated
- [ ] `README.md`: the Docker Hub table has your real user name and working links
- [ ] `docs/monitoring.md` and `docs/chatops.md`: the "Status" notes at the top are updated
- [ ] `kubernetes/` regenerated with your Docker Hub user: `bash scripts/render-manifests.sh`

## Evidence

- [ ] All screenshots in `docs/evidence/README.md` are taken, named as listed, and saved in `docs/evidence/screenshots/`
- [ ] `bash scripts/collect-evidence.sh` was run after the deployment
- [ ] No screenshot or text file shows a password, token, access key or webhook URL

## Nothing secret is committed

- [ ] `bash scripts/ci-checks.sh` passes (it includes the secret scan)
- [ ] `git status` does not list `config/project.env`, `.env`, `*.pem`, `kubeconfig*` or `kubernetes/config/secret.yaml`
- [ ] The Jenkins address and login from the project brief appear nowhere in the repository

## Git

- [ ] Fork is up to date with upstream: `git fetch upstream && git merge upstream/main`
- [ ] Everything is committed and pushed
- [ ] The work is on the `main` branch of your fork (merge `feature/eks-orchestration`)
- [ ] The repository is **public**: open its URL in a private browser window
- [ ] Diagrams render on GitHub (open `README.md` on github.com)

## Submit

- [ ] `docs/submission/submission.txt` filled in: your name, the date, the Docker Hub links
- [ ] The repository link in that file opens your fork
- [ ] The file is uploaded through Vlearn (text, Word or PDF)

## Afterwards

- [ ] Decide with your assessor how long the environment must stay up
- [ ] `bash scripts/cleanup.sh --all` when it is no longer needed
- [ ] `bash scripts/cleanup.sh` shows nothing left; check the bill the next day
