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
| `db_backup_retention_days` | `1` | Days of database backups to keep, from 1 to 35. The AWS Free plan allows only 1 |
| `aws_region` | `eu-west-3` | AWS region |
| `project_name` | `aws-infra-stage` | Prefix of the resource names |

Terraform asks for `db_password`, so you don't need to write it in a file. `terraform.tfvars` is ignored by Git.

## 3. Deploy

```bash
terraform init
terraform plan
terraform apply
```

Then:

1. Confirm the SNS subscription in the email you receive.
2. Wait a few minutes while the server installs Docker and Gitea.
3. Open the address in the `gitea_url` output. The HTTPS certificate is requested when the server starts.

## 4. Set up GitHub Actions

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

If the sign-in fails, see [AccessDenied with OIDC](operations.md#accessdenied-with-oidc).
