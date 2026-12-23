# Getting started

## 1. Create the state bucket

Terraform keeps its state in an S3 bucket that you create once, outside this code:

```bash
aws s3api create-bucket --bucket <state-bucket> --region eu-west-3 \
  --create-bucket-configuration LocationConstraint=eu-west-3
aws s3api put-bucket-versioning --bucket <state-bucket> \
  --versioning-configuration Status=Enabled
```

Put its name in `backend.tf`. Bucket names are unique across AWS, so also change the name of the
backup bucket (`aws_s3_bucket.main` in `main.tf`) or set another `project_name`.

## 2. Set the variables

```bash
cp terraform.tfvars.example terraform.tfvars
```

| Variable | Default | Description |
|---|---|---|
| `admin_cidr` | none | Your public IP as `x.x.x.x/32`, the only one that can open Gitea |
| `alert_email` | none | Address that receives the alarms |
| `db_password` | none | RDS password, letters and digits only |
| `domain_name` | empty | Name used to open Gitea, see step 3 |
| `db_backup_retention_days` | `1` | Days of database backups to keep, from 1 to 35. The AWS Free plan allows only 1 |
| `aws_region` | `eu-west-3` | AWS region |
| `project_name` | `aws-infra-stage` | Prefix of the resource names |

Terraform asks for `db_password`, so you don't need to write it in a file. `terraform.tfvars` is ignored by Git.

## 3. Choose a domain name

[DuckDNS](https://www.duckdns.org) gives free names such as `your-name.duckdns.org`. Create one, then set it in `terraform.tfvars`:

```hcl
domain_name = "your-name.duckdns.org"
```

Without a domain name, Gitea uses its fixed IP address, also over HTTPS.

The DuckDNS token is not needed here. Keep it private and never put it in the repository.

## 4. Deploy

```bash
terraform init
terraform plan
terraform apply
```

Then:

1. Confirm the SNS subscription in the email you receive.
2. On DuckDNS, set the IP address of your name to the `ec2_public_ip` output. The address stays the same until you run
   `terraform destroy`, so do this again after each new deployment.
3. Wait a few minutes while the server installs Docker and Gitea.
4. Open the address in the `gitea_url` output. If the page has no certificate yet, wait: Caddy tries again until the name
   points to the server.

## 5. Set up GitHub Actions

1. In AWS IAM, add GitHub as an OIDC provider and create a role that trusts this repository.
   The role needs permission to manage the resources of this project and to use the state bucket.
2. In GitHub, create an environment named `production` with a required reviewer.
3. Add these repository secrets:

   | Secret | Value |
   |---|---|
   | `AWS_ROLE_ARN` | ARN of the IAM role |
   | `TF_VAR_DB_PASSWORD` | RDS password |
   | `TF_VAR_ADMIN_CIDR` | Allowed IP |
   | `TF_VAR_ALERT_EMAIL` | Address for the alarms |

4. To use a domain name, add a repository **variable** (not a secret) named `DOMAIN_NAME`.

If a secret also exists in the `production` environment, Deploy and Destroy use that one. When your IP address changes,
update `TF_VAR_ADMIN_CIDR` in both places, then run Deploy again.

If the sign-in fails, see [AccessDenied with OIDC](operations.md#accessdenied-with-oidc).
