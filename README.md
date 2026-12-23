# Self-hosted Gitea on AWS with Terraform

[![CI](https://github.com/amen9999/aws-infra-terraform/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/amen9999/aws-infra-terraform/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![Terraform](https://img.shields.io/badge/Terraform-1.10%2B-7B42BC?logo=terraform&logoColor=white)
![AWS](https://img.shields.io/badge/AWS-eu--west--3-FF9900)
![Gitea](https://img.shields.io/badge/Gitea-1.26-609926?logo=gitea&logoColor=white)
![PostgreSQL](https://img.shields.io/badge/RDS%20PostgreSQL-15-4169E1?logo=postgresql&logoColor=white)

This repository describes a complete AWS platform as code: a [Gitea](https://about.gitea.com) Git server,
its private database, backups, alerts and network. GitHub Actions checks every change and deploys it
after a manual approval.

- **Infrastructure as code:** 31 AWS resources, created and destroyed by Terraform.
- **Controlled deployments:** every pull request gets a Terraform plan, and nothing is applied without approval.
- **No stored AWS keys:** GitHub Actions signs in to AWS with OIDC.
- **Free HTTPS:** Caddy gets a Let's Encrypt certificate for a free [DuckDNS](https://www.duckdns.org) name and renews it.
- **Private database:** RDS has no public IP and accepts connections only from the Gitea server.
- **No SSH:** the server is managed with AWS Systems Manager.
- **Daily backups:** Gitea's files go to an encrypted, versioned S3 bucket, and RDS backs up the database.
- **Alerts:** three CloudWatch alarms send an email.
- **Security checks:** Checkov scans every pull request, and each exception is explained in the code.

## Architecture

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/architecture-dark.svg">
  <img src="docs/images/architecture-light.svg" alt="A pull request is checked by GitHub Actions, approved by hand and deployed to AWS by Terraform. Gitea runs on EC2 in a public subnet, is served over HTTPS and uses a private RDS database with daily backups, Secrets Manager, Systems Manager, S3 backups and CloudWatch alarms.">
</picture>

- **Blue, steps 1 to 4:** a change goes through a pull request, the checks and a manual approval, then Terraform applies it.
  The Terraform state is kept in a separate S3 bucket, not shown here.
- **Green:** the administrator opens Gitea over HTTPS, and Gitea uses the PostgreSQL database.
  Port 443 accepts one IP address. Port 80 is open to everyone, but only validates the certificate and redirects to HTTPS.
- **Purple:** the server reads the database password at first boot and receives admin commands.
- **Orange:** Gitea's files are backed up to S3, and alarms are sent by email. RDS keeps its own database backups.
- **Gray:** CloudWatch watches the server and the database.

## Screenshots

These come from a real deployment, made before HTTPS and the database backups were added. The AWS account ID is hidden.

| Gitea running on EC2 | Checks on a pull request |
|---|---|
| [![Gitea repository page](docs/images/gitea.png)](docs/images/gitea.png) | [![Three successful checks on a pull request](docs/images/pull-request-checks.png)](docs/images/pull-request-checks.png) |
| **Deployment after approval** | **CloudWatch alert received by email** |
| [![Approved Terraform deployment](docs/images/deploy-approved.png)](docs/images/deploy-approved.png) | [![CloudWatch alarm email](docs/images/email-alert.png)](docs/images/email-alert.png) |

## CI/CD

| Workflow | Runs on | What it does |
|---|---|---|
| [CI](.github/workflows/ci.yml) | pull requests and `main` | `fmt`, `validate`, TFLint and Checkov, then a plan posted on the pull request |
| [Deploy](.github/workflows/deploy.yml) | a change to a `.tf` file on `main`, or manual start | `terraform apply`, after approval |
| [Destroy](.github/workflows/destroy.yml) | manual start | `terraform destroy`, after typing `destroy` and approval |

## Quick start

**Prerequisites:** an AWS account, the AWS CLI and Terraform 1.10 or later.

1. Clone the repository and [create a bucket for the Terraform state](docs/getting-started.md#1-create-the-state-bucket).
2. Set your IP address and email:

   ```bash
   cp terraform.tfvars.example terraform.tfvars
   ```

3. Deploy. Terraform asks for the database password:

   ```bash
   terraform init
   terraform apply
   ```

4. Point your [DuckDNS name](docs/getting-started.md#3-choose-a-domain-name) to the server, wait a few minutes, then open the `gitea_url` shown by Terraform.

The [getting started guide](docs/getting-started.md) has the details, including the GitHub Actions setup.

> [!IMPORTANT]
> Some resources can be billed, depending on your AWS account. Run `terraform destroy` after a test.

## Repository layout

```text
.
├── .github/workflows/      # CI, Deploy and Destroy
├── vpc.tf                  # Network: VPC, subnets, routes
├── main.tf                 # Security groups, IAM, EC2, S3, RDS, secrets, alarms
├── variables.tf            # Inputs
├── outputs.tf              # Values shown after a deployment
├── providers.tf            # Terraform and AWS provider versions
├── backend.tf              # Remote state in S3, with locking
└── docs/                   # Guides, see below
```

## Documentation

| Guide | Content |
|---|---|
| [Getting started](docs/getting-started.md) | State bucket, variables, first deployment, GitHub Actions setup |
| [Operations](docs/operations.md) | Backups, alarms, admin commands, destroy, common errors |

## Limitations and roadmap

- HTTPS was tested locally with a test certificate authority, and the database backups only with `terraform validate`.
  Neither has been deployed to AWS yet.
- One server and one database instance: no high availability.
- No restore test has been done yet, and `terraform destroy` also deletes the backups.
- The database password is not rotated automatically.

## License

The code in this repository is under the [MIT License](LICENSE).
