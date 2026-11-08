# Infrastructure AWS avec Terraform : Gitea auto-hébergé

Projet Cloud / DevOps : déploiement en Infrastructure as Code d'une forge Git (Gitea) sur AWS,
avec une base de données managée, des sauvegardes automatiques et une supervision par email.

## Objectifs

- Provisionner toute l'infrastructure avec Terraform, sans ressource créée à la main
- Isoler la base de données dans un réseau privé
- Automatiser l'installation de l'application au démarrage de l'instance (`user_data`)
- Sauvegarder les données et superviser l'instance (S3, CloudWatch, SNS)
- Sécuriser les identifiants de la base de données avec AWS Secrets Manager
- Utiliser un backend S3 pour stocker le state Terraform

## Architecture

```mermaid
flowchart LR
    Admin["Administrateur (IP autorisée)"] -->|"HTTP :3000"| EC2

    subgraph AWS["AWS eu-west-3"]

        subgraph VPC["VPC 10.0.0.0/16"]

            subgraph Public["Subnet public"]
                EC2["EC2 t3.micro<br/>Docker + Gitea"]
            end

            subgraph Private["Subnets privés (2 zones)"]
                RDS[("RDS PostgreSQL 15")]
            end

        end

        Secrets["Secrets Manager"]
        S3[("S3 : sauvegardes")]
        CW["CloudWatch : alarmes"]
        SNS["SNS : topic d'alertes"]
        TFSTATE[("S3 : Terraform State")]
    end

    EC2 -->|"5432, SSL"| RDS
    EC2 -->|"GetSecretValue"| Secrets
    EC2 -->|"sauvegarde quotidienne (rôle IAM)"| S3

    CW -->|surveille| EC2
    CW -->|surveille| RDS
    CW -->|alerte| SNS
    SNS -->|email| Admin
```

## Rôle de chaque composant

| Composant | Rôle |
|---|---|
| VPC, 1 subnet public, 2 subnets privés, Internet Gateway, Route Table (`vpc.tf`) | Réseau dédié. Seul le subnet public a une route vers internet. |
| EC2 t3.micro, Amazon Linux 2023 | Exécute Docker et Gitea, installés automatiquement via `user_data`. L'AMI est trouvée par une data source. |
| RDS PostgreSQL 15 | Base de données de Gitea, dans les subnets privés, non accessible depuis internet, connexion en SSL. |
| Security Groups | EC2 : port 3000 limité à l'IP d'administration. RDS : port 5432 accessible uniquement depuis le Security Group de l'EC2. |
| Rôle IAM et instance profile | Droits minimaux : écriture dans `backups/*` du bucket, accès AWS Systems Manager et lecture des secrets AWS Secrets Manager. |
| AWS Secrets Manager | Stockage sécurisé des identifiants PostgreSQL récupérés dynamiquement par l'instance EC2. |
| S3 avec versioning | Reçoit une sauvegarde quotidienne (cron, 3 h) des données de Gitea. |
| Backend S3 Terraform | Stockage distant et versionné du state Terraform. |
| CloudWatch et SNS | Trois alarmes : CPU élevé, échec des contrôles de statut EC2 et faible espace disque disponible sur RDS. |

## Choix de sécurité

- Base de données en subnet privé, sans IP publique
- Aucun port SSH ouvert : accès à l'instance par AWS Systems Manager
- Port applicatif limité à une seule IP (variable `admin_cidr`)
- Rôle IAM limité au strict nécessaire
- Communication SSL entre Gitea et PostgreSQL
- Identifiants PostgreSQL stockés dans AWS Secrets Manager
- Lecture des secrets par IAM (`secretsmanager:GetSecretValue`)
- Aucun secret dans le dépôt : `.gitignore` exclut le state et les fichiers `.tfvars`

## Déploiement

Prérequis : Terraform >= 1.0, AWS CLI configuré, un compte AWS.

```bash
terraform init
cp terraform.tfvars.example terraform.tfvars   # renseigner admin_cidr et alert_email
terraform apply                                # le mot de passe RDS est demandé
```

Le state Terraform est stocké dans un backend S3 distant :

```text
aws-infra-stage-tfstate-552595042236
```

Gitea est accessible sur `http://<ec2_public_ip>:3000` (affiché dans les outputs).

Après le `apply`, confirmer l'abonnement SNS reçu par email pour activer les alertes.

## Validation

Déployé et testé sur AWS (eu-west-3) :

- Gitea s'installe et se connecte à RDS (SSL) avec la configuration issue du code, un dépôt de test est créé
- Les identifiants PostgreSQL sont récupérés automatiquement depuis AWS Secrets Manager
- La sauvegarde s'exécute via Systems Manager et dépose une archive dans S3
- Les alertes SNS sont reçues par email
- Le backend Terraform S3 fonctionne correctement
- Trois alarmes CloudWatch sont déployées :
  - CPU élevé sur l'instance EC2
  - Échec des contrôles de statut EC2
  - Faible espace disponible sur RDS

## Outputs Terraform

```text
ec2_public_ip
ec2_instance_id
rds_endpoint
s3_bucket_name
cloudwatch_alarm
status_check_alarm
rds_storage_alarm
```

## Limites connues et améliorations possibles

- Le script sauvegarde les fichiers de Gitea, pas la base RDS (pas de snapshots automatiques) ; la restauration n'a pas été testée
- Pas de HTTPS ni de Load Balancer
- Une seule instance dans une seule zone (pas de haute disponibilité)
- Supervision limitée à trois alarmes CloudWatch
- Le bucket S3 de sauvegarde utilise un nom fixe
- Code non découpé en modules Terraform

## Technologies utilisées

- Terraform
- AWS EC2
- AWS VPC
- AWS RDS PostgreSQL
- AWS S3
- AWS IAM
- AWS Secrets Manager
- AWS CloudWatch
- AWS SNS
- AWS Systems Manager
- Docker
- Gitea 28.3.0
