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

### Gitea files

A cron job archives Gitea's files every day at 3:00 UTC and sends them to S3. Archives expire after 90 days.
To run a backup now and list the archives:

```bash
aws ssm send-command --instance-ids <ec2_instance_id> \
  --document-name AWS-RunShellScript \
  --parameters commands=/usr/local/bin/backup-gitea.sh
aws s3 ls s3://<s3_bucket_name>/backups/
```

![Backup archive listed in S3](images/s3-backup.png)

### Database

RDS makes an automatic backup every day between 2:00 and 2:30 UTC, just before the files. It also keeps the
transaction logs, so the database can be restored to any moment in the retention period, up to about the last 5 minutes.
The retention is 1 day by default, see `db_backup_retention_days`.

![Automatic backup of the database in RDS](images/rds-backup.png)

### Restore the database

This was tested on AWS on 23 December 2026: an issue was created in Gitea, the database was restored to a second instance,
the issue was deleted, then Gitea was connected to the copy and the issue was back.

![The deleted issue is back in Gitea after the restore](images/restore-test.png)

1. Restore the backups to a second database. The original one is not changed:

   ```bash
   SG=$(aws rds describe-db-instances --db-instance-identifier aws-infra-stage-db \
     --query 'DBInstances[0].VpcSecurityGroups[0].VpcSecurityGroupId' --output text)
   aws rds restore-db-instance-to-point-in-time \
     --source-db-instance-identifier aws-infra-stage-db \
     --target-db-instance-identifier aws-infra-stage-db-restore \
     --use-latest-restorable-time \
     --db-instance-class db.t3.micro \
     --db-subnet-group-name aws-infra-stage-db-subnet-group \
     --vpc-security-group-ids $SG \
     --no-publicly-accessible
   aws rds wait db-instance-available --db-instance-identifier aws-infra-stage-db-restore
   ```

   To go back to a precise moment, replace `--use-latest-restorable-time` with `--restore-time <UTC time>`.

2. On the server, opened with Session Manager, connect Gitea to the copy:

   ```bash
   sudo docker inspect gitea --format '{{range .Config.Env}}{{println .}}{{end}}' | grep '^GITEA__' \
     | sed 's/aws-infra-stage-db\./aws-infra-stage-db-restore./' | sudo tee /root/gitea.env > /dev/null
   sudo docker rm -f gitea
   sudo docker run -d --name gitea --network web --restart unless-stopped \
     --env-file /root/gitea.env -v /data/gitea:/data gitea/gitea:1.26
   ```

3. Check the data in Gitea.

Terraform does not manage the copy. After a test, delete it before running Destroy, because it uses the same network:

```bash
aws rds delete-db-instance --skip-final-snapshot \
  --db-instance-identifier aws-infra-stage-db-restore
aws rds wait db-instance-deleted --db-instance-identifier aws-infra-stage-db-restore
```

## HTTPS

Caddy runs next to Gitea and gets a free Let's Encrypt certificate for the domain name, or for the IP address if no name is set.
It is valid for about 6 days and Caddy renews it automatically, which needs port 80 to stay open.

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

This also deletes the database, its automatic backups and the backup bucket with its content. The state bucket stays.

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

### The page times out

Port 443 only accepts the address in `admin_cidr`. If port 80 answers but port 443 does not, your public IP address has
probably changed: update `admin_cidr` and deploy again.

### The HTTPS certificate is missing

Check that the domain name points to the `ec2_public_ip` output. Then read the Caddy log, which shows the answer from Let's Encrypt:

```bash
aws ssm send-command --instance-ids <ec2_instance_id> \
  --document-name AWS-RunShellScript \
  --parameters commands="docker logs --tail 50 caddy"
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
