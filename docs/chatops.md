# ChatOps notifications (optional bonus)

This part is optional. The core project works without it: if the topics do not exist,
`scripts/notify.sh` prints a warning and the pipeline carries on.

> Status: the CloudFormation template passes `cfn-lint` and the Lambda handler was exercised
> offline with stubbed AWS and webhook calls. It has **not** been deployed to AWS yet
> (START-HERE step 15).

## What it does

```mermaid
flowchart LR
  j["Jenkins post section<br/>scripts/notify.sh"] -->|success| t1["SNS topic<br/>streamingapp-deploy-success"]
  j -->|failure| t2["SNS topic<br/>streamingapp-deploy-failure"]
  cw["CloudWatch alarms"] --> t3["SNS topic<br/>streamingapp-alarms"]
  t1 --> l["Lambda<br/>streamingapp-chatops-notifier"]
  t2 --> l
  t3 --> l
  l --> s["Slack channel"]
  l --> tg["Telegram chat"]
  t1 -.-> e["E-mail (optional)"]
  t2 -.-> e
```

| Piece | Name | Defined in |
| --- | --- | --- |
| Success topic | `streamingapp-deploy-success` | `infrastructure/chatops/chatops.yaml` |
| Failure topic | `streamingapp-deploy-failure` | same |
| Forwarder | Lambda `streamingapp-chatops-notifier` (Python, inline code) | same |
| Chat credentials | SSM SecureString parameters under `/streamingapp/chatops/` | created by `setup-chatops.sh` from a hidden prompt |
| Publisher | `scripts/notify.sh <success or failure> <subject> <message>` | called in the Jenkinsfile `post` section |

## Security

- The Slack webhook URL or Telegram bot token is typed at a hidden prompt and stored encrypted in
  SSM Parameter Store. It is never in the repository, in Jenkins, or in the CloudFormation template.
- The Lambda role may read only `/streamingapp/chatops/*` and write its own logs.
- The Lambda never logs the credential or the full message when a channel is configured.
- Jenkins may publish only to the two `streamingapp-deploy-*` topics.

## Set it up

### Slack

1. In Slack: **Apps > Incoming Webhooks > Add to Slack**, choose the channel, copy the webhook URL
   (it starts with `https://hooks.slack.com/services/`).
2. Run:
   ```bash
   bash infrastructure/chatops/setup-chatops.sh --slack
   ```
   Paste the URL at the prompt (nothing is shown while you paste).

### Telegram

1. In Telegram, talk to **@BotFather**, send `/newbot`, follow the prompts and copy the bot token.
2. Add the bot to your group, send a message in the group, then open
   `https://api.telegram.org/bot<token>/getUpdates` in a browser and read `chat.id`.
3. Run:
   ```bash
   bash infrastructure/chatops/setup-chatops.sh --telegram
   ```

### E-mail only, or as well

```bash
bash infrastructure/chatops/setup-chatops.sh --email you@example.com
```

Confirm the two subscription e-mails from AWS. Options can be combined, for example
`--slack --email you@example.com`.

The script deploys the stack, forwards CloudWatch alarms as well if the alarm topic already
exists (run `setup-monitoring.sh` first, or run this script again later), and sends two test
messages.

## Test

```bash
bash infrastructure/chatops/setup-chatops.sh --test
# or directly
bash scripts/notify.sh success "Manual test" "Hello from the command line"
bash scripts/notify.sh failure "Manual test" "This is what a failure looks like"
```

Expected: two messages in the channel within a few seconds. If nothing arrives:

```bash
aws logs tail /aws/lambda/streamingapp-chatops-notifier --since 10m
```

| Log line | Meaning |
| --- | --- |
| `No chat channel configured` | No SSM parameter exists yet; run the script with `--slack` or `--telegram` |
| `HTTP Error 404` or `403` | The webhook URL or bot token is wrong or was revoked; run the script again to replace it |
| No log stream at all | The Lambda was not invoked: check the SNS subscriptions in the console |

## In the pipeline

The Jenkinsfile calls `scripts/notify.sh` from its `post { success { ... } failure { ... } }`
blocks when the `NOTIFY` parameter is on. The message contains the job name, build number, image
tag and a link to the build. The Jenkins EC2 role already has permission to publish to the two
topics.

## Remove

```bash
bash scripts/cleanup.sh --chatops
```

Deletes the stack (topics, Lambda, role, log group) and the SSM parameters. Also revoke the Slack
webhook or the Telegram bot if you no longer need them.
