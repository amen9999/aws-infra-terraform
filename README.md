# ☁️ AWS Infra Terraform — Gitea auto-hébergé avec CI/CD

> Déploiement en Infrastructure as Code d'une forge Git (Gitea) sur AWS : réseau privé, base managée, secrets protégés, sauvegardes automatiques, supervision par email et chaîne CI/CD GitHub Actions sécurisée (OIDC, Checkov, approbation manuelle).

**🇬🇧 In short:** Terraform project that deploys a self-hosted Git server (Gitea) on AWS: a dedicated VPC, a private encrypted RDS PostgreSQL database, credentials in Secrets Manager, daily S3 backups, and CloudWatch alarms sent by email. GitHub Actions checks every pull request (format, validation, TFLint, Checkov, Terraform plan) and deploys after manual approval, using OIDC instead of stored AWS keys. The rest of this README is in French.

![Terraform](https://img.shields.io/badge/Terraform-1.10%2B-7B42BC?logo=terraform&logoColor=white)
![AWS](https://img.shields.io/badge/AWS-eu--west--3-FF9900)
![GitHub Actions](https://img.shields.io/badge/GitHub%20Actions-CI%2FCD-2088FF?logo=githubactions&logoColor=white)
![Checkov](https://img.shields.io/badge/Checkov-68%20passed%20%2F%200%20failed-brightgreen)
![Docker](https://img.shields.io/badge/Docker-Conteneurisation-2496ED?logo=docker&logoColor=white)
![Gitea](https://img.shields.io/badge/Gitea-1.26-609926?logo=gitea&logoColor=white)
![PostgreSQL](https://img.shields.io/badge/RDS%20PostgreSQL-15-4169E1?logo=postgresql&logoColor=white)

---

## 📋 Table des matières

- [Architecture](#️-architecture)
- [Prérequis](#-prérequis)
- [Installation rapide](#-installation-rapide)
- [Services et outputs](#-services-et-outputs)
- [Pipeline CI/CD](#-pipeline-cicd)
- [Commandes utiles](#️-commandes-utiles)
- [Monitoring](#-monitoring)
- [Sécurité](#-sécurité)
- [Captures](#-captures)
- [Coûts et nettoyage](#-coûts-et-nettoyage)
- [Limites et améliorations possibles](#-limites-et-améliorations-possibles)
- [Structure du projet](#-structure-du-projet)
- [Licence](#-licence)

---

## 🏗️ Architecture

![Architecture AWS](docs/architecture.png)

```
┌──────────────────────── AWS — Région Paris (eu-west-3) ────────────────────────┐
│                                                                                │
│  ┌──────────────────────── VPC 10.0.0.0/16 ────────────────────────┐           │
│  │                                                                 │           │
│  │  Internet Gateway                                               │           │
│  │        │                                                        │           │
│  │  ┌─ Subnet public 10.0.1.0/24 ───────────────┐                  │  S3 (backups/)
│  │  │  EC2 t3.micro — Docker + Gitea :3000      │ ──── cron 3h ──► │  CloudWatch (3 alarmes)
│  │  └───────────────────┬───────────────────────┘                  │    └─► SNS ─► email
│  │                      │ PostgreSQL 5432 (SSL)                    │  Secrets Manager
│  │  ┌─ Subnets privés 10.0.2.0/24 + 10.0.3.0/24 ┐                  │  Systems Manager
│  │  │  RDS PostgreSQL 15 (sans IP publique)     │                  │           │
│  │  └───────────────────────────────────────────┘                  │           │
│  └─────────────────────────────────────────────────────────────────┘           │
└────────────────────────────────────────────────────────────────────────────────┘
```

| Composant | Rôle |
|---|---|
| **VPC** + 1 subnet public + 2 subnets privés | Réseau dédié ; seul le subnet public a une route vers Internet |
| **EC2 t3.micro** (Amazon Linux 2023) | Docker + Gitea, installés automatiquement par `user_data` |
| **RDS PostgreSQL 15** | Base de Gitea, privée, chiffrée, connexion SSL |
| **Secrets Manager** | Identifiants de la base, lus par l'instance au démarrage |
| **S3** | Sauvegardes quotidiennes, versionnées et chiffrées (KMS) |
| **CloudWatch + SNS** | 3 alarmes, notification par email |
| **Systems Manager** | Administration de l'instance **sans SSH** |
| **IAM** | Rôle minimal pour l'instance, rôle OIDC pour la CI/CD |

📦 **29 ressources AWS** + 2 data sources, toutes décrites en code.

---

## ✅ Prérequis

| Outil | Version minimale | Vérification |
|---|---|---|
| Terraform | 1.10 (pour `use_lockfile`) | `terraform version` |
| AWS CLI | 2.x | `aws --version` |
| Git | 2.x | `git --version` |
| Python + pip (optionnel, Checkov local) | 3.9+ | `python --version` |
| Compte AWS | Voir [Coûts et nettoyage](#-coûts-et-nettoyage) | `aws sts get-caller-identity` |

---

## ⚡ Installation rapide

> En usage normal, le déploiement passe par la [CI/CD](#-pipeline-cicd). L'installation locale sert au premier déploiement ou au dépannage.

### 1. Cloner le projet

```bash
git clone https://github.com/amen9999/aws-infra-terraform.git
cd aws-infra-terraform
```

### 2. Configurer les identifiants AWS (PowerShell)

```powershell
$env:AWS_ACCESS_KEY_ID="VOTRE_CLE"
$env:AWS_SECRET_ACCESS_KEY="VOTRE_SECRET"
$env:AWS_DEFAULT_REGION="eu-west-3"
aws sts get-caller-identity
```

### 3. Créer le bucket du backend (une seule fois)

```bash
aws s3api create-bucket --bucket <nom-du-bucket-tfstate> --region eu-west-3 --create-bucket-configuration LocationConstraint=eu-west-3
aws s3api put-bucket-versioning --bucket <nom-du-bucket-tfstate> --versioning-configuration Status=Enabled
```

Puis renseigner ce nom dans `backend.tf`.

### 4. Renseigner les variables

```bash
cp terraform.tfvars.example terraform.tfvars
```

| Variable | Valeur par défaut | Description |
|---|---|---|
| `aws_region` | `eu-west-3` | Région de déploiement |
| `project_name` | `aws-infra-stage` | Préfixe des noms et des tags |
| `admin_cidr` | — (sensible) | Votre IP publique en `/32` (accès au port 3000) |
| `alert_email` | — (sensible) | Destinataire des alertes |
| `db_password` | — (sensible) | Mot de passe RDS, alphanumérique, demandé au `apply` |

### 5. Déployer

```bash
terraform init
terraform plan
terraform apply
```

Résultat attendu :
```
Apply complete! Resources: 29 added, 0 changed, 0 destroyed.
```

### 6. Finaliser

1. Confirmer l'abonnement SNS reçu par email.
2. Attendre 2 à 3 minutes que `user_data` installe Gitea.
3. Ouvrir `http://<ec2_public_ip>:3000`.

---

## 🌐 Services et outputs

| Service | Accès |
|---|---|
| **Gitea** | `http://<ec2_public_ip>:3000` (depuis l'IP `admin_cidr` uniquement) |
| **Console AWS** | https://eu-west-3.console.aws.amazon.com/ |
| **Workflows** | onglet **Actions** du dépôt |

| Output | Description |
|---|---|
| `ec2_public_ip` | IP publique de l'instance |
| `ec2_instance_id` | ID de l'instance (pour SSM) |
| `rds_endpoint` | Endpoint PostgreSQL |
| `s3_bucket_name` | Bucket des sauvegardes |
| `cloudwatch_alarm` | Alarme CPU |
| `status_check_alarm` | Alarme contrôles de statut |
| `rds_storage_alarm` | Alarme espace disque RDS |

---

## 🔄 Pipeline CI/CD

Trois workflows GitHub Actions, **sans aucune clé AWS stockée** (connexion par OIDC) :

```
Branche + Pull Request
    ↓
CI (ci.yml)
    ├── terraform fmt -check
    ├── terraform validate
    ├── TFLint
    └── Checkov (bloquant) ───────► Rapport sécurité
    ↓
terraform plan (via OIDC) ────────► Commentaire dans la PR
    ↓
Revue + merge sur main (branche protégée)
    ↓
Approbation manuelle (environnement production)
    ↓
Deploy (deploy.yml) : plan + apply ──► 29 ressources

Lancement manuel + "destroy" + approbation
    ↓
Destroy (destroy.yml) : terraform destroy
```

| Workflow | Déclencheur | Approbation |
|---|---|---|
| `ci.yml` | Pull request et push sur `main` | Non (plan uniquement sur les PR) |
| `deploy.yml` | Push sur `main` modifiant des `.tf` | ✅ Oui |
| `destroy.yml` | Manuel (saisir `destroy`) | ✅ Oui |

### Déployer une modification

```bash
git checkout -b feature/ma-modif
# modifier le code
git add .
git commit -m "feat: ma modification"
git push -u origin feature/ma-modif
```

```
GitHub → Pull request → vérifier la CI et le plan → Merge
GitHub → Actions → Deploy → Review deployments → Approve
```

### Détruire l'infrastructure

```
GitHub → Actions → Destroy → Run workflow → saisir "destroy" → Approve
```

### Secrets GitHub configurés

| Secret | Usage |
|---|---|
| `AWS_ROLE_ARN` | Rôle IAM assumé par OIDC |
| `TF_VAR_DB_PASSWORD` | Mot de passe RDS |
| `TF_VAR_ADMIN_CIDR` | IP autorisée sur Gitea |
| `TF_VAR_ALERT_EMAIL` | Destinataire des alertes |

---

## 🛠️ Commandes utiles

### Terraform

```bash
terraform fmt -recursive          # formater le code
terraform validate                # vérifier la syntaxe
terraform output                  # afficher les outputs
terraform output -raw ec2_public_ip
terraform state list              # lister les ressources gérées
terraform apply -replace="aws_instance.main"   # recréer l'instance (relance user_data)
```

### Administration sans SSH (Systems Manager)

```bash
# Vérifier que l'instance est enregistrée
aws ssm describe-instance-information --query "InstanceInformationList[].[InstanceId,PingStatus]" --output text

# Lancer la sauvegarde à distance
aws ssm send-command --instance-ids <ec2_instance_id> --document-name AWS-RunShellScript --parameters commands=/usr/local/bin/backup-gitea.sh

# Vérifier les archives dans S3
aws s3 ls s3://<s3_bucket_name>/backups/
```

---

## 📊 Monitoring

### Alarmes CloudWatch

| Alarme | Métrique | Seuil | Détecte |
|---|---|---|---|
| `aws-infra-stage-cpu-high` | `CPUUtilization` (EC2) | > 80 %, 2 × 120 s | Instance saturée |
| `aws-infra-stage-status-check` | `StatusCheckFailed` (EC2) | > 0, 1 × 60 s | Panne instance ou hôte |
| `aws-infra-stage-rds-storage-low` | `FreeStorageSpace` (RDS) | < 2 Go, 1 × 300 s | Base bientôt pleine |

Toutes publient dans le topic SNS `aws-infra-stage-alerts` → email.

### Tester la chaîne d'alerte

```bash
aws cloudwatch set-alarm-state --alarm-name aws-infra-stage-cpu-high --state-value ALARM --state-reason Test
```

Un email « ALARM » doit arriver en moins d'une minute ; l'alarme revient seule à l'état `OK`.

### Sauvegardes

```
Cron quotidien (3 h UTC) → archive tar.gz de /data/gitea → s3://<bucket>/backups/
Rétention : 90 jours (anciennes versions : 30 jours)
```

---

## 🔐 Sécurité

### Mesures en place

| Domaine | Mesure |
|---|---|
| Réseau | RDS en subnet privé sans IP publique ; port 3000 limité à une IP `/32` |
| Flux sortants | EC2 : 443 et 5432 (subnets privés) uniquement ; RDS : aucun ; SG par défaut verrouillé |
| Accès | Aucun port SSH : administration par Systems Manager |
| Identités | Rôle IAM minimal pour l'instance ; CI/CD par OIDC, sans clé longue durée |
| Chiffrement | Disque EC2, stockage RDS, bucket S3 (KMS), connexion PostgreSQL en SSL |
| Instance | IMDSv2 obligatoire |
| Secrets | Identifiants RDS dans Secrets Manager ; `.tfvars` et state exclus du dépôt ; IP admin, e-mail et mot de passe masqués dans les plans publiés |
| State | Backend S3 avec verrouillage (`use_lockfile = true`) |

### Checkov (analyse statique de l'IaC)

```bash
pip install checkov
checkov -d . --framework terraform --compact
```

| Résultat | Nombre | Détail |
|---|---|---|
| 🟢 Passed | 68 | Contrôles réussis |
| 🔴 Failed | 0 | Bloquant dans la CI |
| 🟡 Skipped | 17 | Exceptions justifiées dans le code (`# checkov:skip=...`) |

Les exceptions concernent des options payantes ou hors périmètre d'une démo (Multi-AZ, Flow Logs, monitoring détaillé, clés KMS dédiées…) ou incompatibles avec le projet (protection contre la suppression, chiffrement SNS par la clé gérée).

---

## 📸 Captures

Captures réalisées lors d'un déploiement réel, recadrées, avec l'identifiant du compte AWS et l'ARN masqués.

| Gitea déployé sur EC2 | Vérifications de la pull request |
|---|---|
| ![Gitea déployé sur EC2](docs/screenshots/02-gitea-test-repo.png) | ![Vérifications de la pull request](docs/screenshots/08-pr-checks.png) |

| Déploiement après approbation manuelle | Alerte CloudWatch reçue par e-mail |
|---|---|
| ![Déploiement approuvé](docs/screenshots/11-deploy-approved.png) | ![Alerte par e-mail](docs/screenshots/06-sns-email-alert.png) |

Autres captures (VPC, sauvegarde S3, Checkov, destruction par le pipeline) : [docs/screenshots](docs/screenshots).

---

## 💰 Coûts et nettoyage

L'infrastructure est volontairement petite : une instance `t3.micro`, une base `db.t3.micro` avec 20 Go, sans Multi-AZ ni NAT Gateway. Selon le compte AWS et son offre gratuite, certaines ressources peuvent être facturées (EC2, RDS, adresse IPv4 publique, Secrets Manager) : vérifier avec le [calculateur AWS](https://calculator.aws/) avant de déployer.

Pour ne rien laisser tourner après un test, lancer **Actions → Destroy** ou `terraform destroy`. Le bucket S3 du state n'est pas géré par ce code et reste en place. Le bucket des sauvegardes, lui, est supprimé avec son contenu (`force_destroy = true`).

---

## 🚧 Limites et améliorations possibles

| Limite actuelle | Amélioration possible |
|---|---|
| Gitea accessible en HTTP sur le port 3000 | HTTPS avec un nom de domaine et un certificat |
| Une seule instance EC2 et RDS sans Multi-AZ | Multi-AZ pour la base, plusieurs instances derrière un load balancer |
| La sauvegarde S3 couvre les fichiers de Gitea, pas la base RDS | Sauvegardes automatiques RDS et test de restauration |
| Mot de passe RDS sans rotation automatique | Rotation par Secrets Manager |
| Nom du bucket de sauvegarde fixe | Suffixe unique pour pouvoir redéployer dans un autre compte |

---

## 📁 Structure du projet

```
aws-infra-terraform/
├── .github/
│   └── workflows/
│       ├── ci.yml                # PR : fmt, validate, TFLint, Checkov, plan
│       ├── deploy.yml            # main : plan + apply après approbation
│       └── destroy.yml           # manuel : destroy après approbation
├── docs/
│   ├── architecture.png          # Schéma d'architecture
│   └── screenshots/              # Captures des déploiements et de la CI/CD
├── .tflint.hcl                   # Configuration TFLint
├── backend.tf                    # Backend S3 du state (avec verrou)
├── providers.tf                  # Version de Terraform et provider AWS
├── variables.tf                  # Variables d'entrée
├── vpc.tf                        # VPC, subnets, Internet Gateway, routage
├── main.tf                       # SG, IAM, EC2, S3, RDS, Secrets Manager, SNS, CloudWatch
├── outputs.tf                    # Valeurs affichées après le déploiement
├── terraform.tfvars.example      # Modèle de variables (sans secret)
├── .terraform.lock.hcl           # Versions verrouillées du provider
├── .gitignore                    # Exclut le state, les .tfvars et les plans
├── LICENSE                       # Licence MIT
└── README.md                     # Documentation
```

---

## 📄 Licence

Projet distribué sous licence [MIT](LICENSE).
