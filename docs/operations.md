# Operations

## Change the infrastructure

1. Create a branch, change the code and open a pull request.
2. Read the Terraform plan posted on the pull request, then merge.
3. In **Actions > Deploy**, review and approve the deployment.

A change to `user_data` only applies to a new server:

```bash
terraform apply -replace="aws_instance.main"
```

## Backups

A cron job archives Gitea's files every day at 3:00 UTC and sends them to S3. Archives expire after 90 days.
To run a backup now and list the archives:

```bash
aws ssm send-command --instance-ids <ec2_instance_id> \
  --document-name AWS-RunShellScript \
  --parameters commands=/usr/local/bin/backup-gitea.sh
aws s3 ls s3://<s3_bucket_name>/backups/
```

![Backup archive listed in S3](images/s3-backup.png)

## Alarms

| Alarm | Condition |
|---|---|
| `aws-infra-stage-cpu-high` | EC2 CPU above 80% for two periods of 2 minutes |
| `aws-infra-stage-status-check` | EC2 status check failed |
| `aws-infra-stage-rds-storage-low` | Less than 2 GiB free on RDS |

![The three CloudWatch alarms, one of them triggered for a test](images/cloudwatch-alarms.png)

To test the email:

```bash
aws cloudwatch set-alarm-state --alarm-name aws-infra-stage-cpu-high \
  --state-value ALARM --state-reason "Test"
```

## Destroy

Run **Actions > Destroy**, type `destroy` and approve, or run `terraform destroy` locally.

This also deletes the database and the backup bucket with its content. The state bucket stays.

## Security checks

```bash
pip install checkov
checkov -d . --framework terraform --compact
```

Skipped checks are paid options or don't fit a demo. The reason is next to each `checkov:skip` in the code.

## Common errors

### Gitea does not answer

Read the startup log of the server:

```bash
aws ssm send-command --instance-ids <ec2_instance_id> \
  --document-name AWS-RunShellScript \
  --parameters commands="tail -n 50 /var/log/cloud-init-output.log"
```

### AccessDenied with OIDC

The `sub` value in the trust policy of the role must match the one GitHub sends. It can include
numeric IDs, for example `repo:<owner>@<owner_id>/<repo>@<repo_id>:pull_request`. The
`AssumeRoleWithWebIdentity` event in CloudTrail shows the exact value.

### The state is locked

Another plan or apply is running: wait for it to finish. If you are sure that nothing is running:

```bash
terraform force-unlock <LOCK_ID>
```
