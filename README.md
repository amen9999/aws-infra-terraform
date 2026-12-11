# Infrastructure AWS avec Terraform : Gitea auto-hébergé

Projet Cloud / DevOps : déploiement en Infrastructure as Code d'une forge Git (Gitea) sur AWS,
avec une base de données managée, des sauvegardes automatiques, une supervision par email
et une chaîne CI/CD GitHub Actions sécurisée (OIDC, Checkov, approbation manuelle).

## Objectifs

- Provisionner toute l'infrastructure avec Terraform, sans ressource créée à la main
- Isoler la base de données dans un réseau privé
- Automatiser l'installation de l'application au démarrage de l'instance (`user_data`)
- Sauvegarder les données et superviser l'instance (S3, CloudWatch, SNS)
- Sécuriser les identifiants de la base de données avec AWS Secrets Manager
- Stocker et verrouiller le state Terraform dans un backend S3
- Déployer uniquement via une chaîne CI/CD : revue du plan, analyse de sécurité, approbation

## Architecture

![Architecture AWS](docs/architecture.png)

L'instance joint S3, Secrets Manager et Systems Manager par leurs points d'accès publics (HTTPS via l'Internet Gateway). Le bucket du backend Terraform n'est pas représenté.

## Rôle de chaque composant

| Composant | Rôle |
|---|---|
| VPC, 1 subnet public, 2 subnets privés, Internet Gateway, Route Table (`vpc.tf`) | Réseau dédié. Seul le subnet public a une route vers internet. Le Security Group par défaut du VPC est verrouillé (aucune règle). |
| EC2 t3.micro, Amazon Linux 2023 | Exécute Docker et Gitea (`gitea/gitea:1.26`), installés automatiquement via `user_data`. AMI trouvée par une data source, IMDSv2 obligatoire, disque chiffré. |
| RDS PostgreSQL 15 | Base de données de Gitea, dans les subnets privés, sans IP publique, stockage chiffré, connexion en SSL. |
| Security Groups | EC2 : entrée sur le port 3000 depuis l'IP d'administration uniquement ; sortie limitée à HTTPS (443) et à PostgreSQL (5432) vers les subnets privés. RDS : entrée sur 5432 depuis le Security Group de l'EC2 uniquement, aucune sortie. |
| Rôle IAM et instance profile | Droits minimaux : écriture dans `backups/*` du bucket, accès AWS Systems Manager et lecture du secret RDS. |
| AWS Secrets Manager | Stockage des identifiants PostgreSQL, lus par l'instance au démarrage. |
| S3 | Sauvegarde quotidienne (cron, 3 h UTC) des données de Gitea. Versioning, chiffrement KMS, accès public bloqué, cycle de vie (sauvegardes expirées après 90 jours, anciennes versions après 30 jours). |
| Backend S3 Terraform | Stockage distant du state, avec verrouillage (`use_lockfile = true`). |
| CloudWatch et SNS | Trois alarmes : CPU élevé, échec des contrôles de statut EC2 et faible espace disque sur RDS, notifiées par email. |

Au total : **29 ressources AWS** et 2 data sources.

## Chaîne CI/CD (GitHub Actions)

```mermaid
flowchart LR
    PR[Pull request] --> CI["CI : fmt, validate,<br/>TFLint, Checkov"]
    CI --> PLAN["terraform plan<br/>publié dans la PR"]
    PLAN --> MERGE[Revue et merge<br/>sur main]
    MERGE --> APPROVE{{Approbation<br/>environnement production}}
    APPROVE --> APPLY[plan + apply]
    MANUAL[Lancement manuel] --> APPROVE2{{Approbation}} --> DESTROY[terraform destroy]
```

| Workflow | Déclencheur | Rôle |
|---|---|---|
| `ci.yml` | Pull request et push sur `main` | `terraform fmt -check`, `validate`, TFLint, Checkov (bloquant). Sur les PR : `terraform plan` publié en commentaire. |
| `deploy.yml` | Push sur `main` modifiant des fichiers `.tf` | `plan` puis `apply`, dans l'environnement `production` (approbation obligatoire). |
| `destroy.yml` | Manuel (saisir `destroy`) | `terraform destroy`, dans l'environnement `production` (approbation obligatoire). |

Points clés :

- **Aucune clé AWS stockée** : les workflows assument le rôle IAM `github-actions-terraform` via **OIDC**. La politique de confiance n'accepte que les pull requests de ce dépôt et l'environnement `production`.
- **Branche `main` protégée** : pull request obligatoire et les trois vérifications de la CI doivent réussir.
- **Concurrence** : un seul workflow à la fois peut modifier le state (groupe `terraform-state` + verrou S3).
- **Checkov** : 68 contrôles réussis, 0 échec, 17 exceptions justifiées directement dans le code (`# checkov:skip=...`).

Secrets GitHub utilisés : `AWS_ROLE_ARN`, `TF_VAR_DB_PASSWORD`, `TF_VAR_ADMIN_CIDR`, `TF_VAR_ALERT_EMAIL`.

## Choix de sécurité

- Base de données en subnet privé, sans IP publique, stockage chiffré
- Aucun port SSH ouvert : accès à l'instance par AWS Systems Manager
- Port applicatif limité à une seule IP (variable `admin_cidr`)
- Flux sortants restreints (443 et 5432 vers les subnets privés uniquement)
- IMDSv2 obligatoire et disque EC2 chiffré
- Rôle IAM de l'instance limité au strict nécessaire
- Communication SSL entre Gitea et PostgreSQL
- Identifiants PostgreSQL stockés dans AWS Secrets Manager
- Bucket S3 chiffré (KMS) et accès public bloqué
- Déploiement par OIDC, sans clé d'accès longue durée
- Analyse de sécurité automatique (Checkov) sur chaque pull request
- Aucun secret dans le dépôt : `.gitignore` exclut le state et les fichiers `.tfvars`

## Déploiement

### Via la CI/CD (méthode normale)

1. Créer une branche, modifier le code, ouvrir une pull request vers `main`.
2. Vérifier que la CI passe et relire le plan publié dans la PR.
3. Merger, puis approuver le déploiement dans l'onglet **Actions**.
4. Pour tout supprimer : **Actions → Destroy → Run workflow**, saisir `destroy`, puis approuver.

### En local (premier déploiement ou dépannage)

Prérequis : Terraform >= 1.10 (nécessaire pour `use_lockfile`), AWS CLI configuré, un compte AWS.

```bash
terraform init
cp terraform.tfvars.example terraform.tfvars   # renseigner admin_cidr et alert_email
terraform apply                                # le mot de passe RDS est demandé
```

Le bucket du backend est défini dans `backend.tf` ; il doit exister avant le premier `terraform init`.

Gitea est accessible sur `http://<ec2_public_ip>:3000` (affiché dans les outputs).

Après le `apply`, confirmer l'abonnement SNS reçu par email pour activer les alertes.

## Commandes utiles

Après un déploiement (PowerShell ou bash, depuis le dossier du projet) :

```bash
# Identité AWS utilisée
aws sts get-caller-identity

# Valeurs utiles
terraform output
terraform output -raw ec2_public_ip

# Vérifier que l'instance est enregistrée dans Systems Manager
aws ssm describe-instance-information --query "InstanceInformationList[].[InstanceId,PingStatus]" --output text

# Lancer la sauvegarde à distance (sans SSH), puis vérifier le bucket
aws ssm send-command --instance-ids <ec2_instance_id> --document-name AWS-RunShellScript --parameters commands=/usr/local/bin/backup-gitea.sh
aws s3 ls s3://<s3_bucket_name>/backups/

# Tester la chaîne d'alerte (CloudWatch -> SNS -> email)
aws cloudwatch set-alarm-state --alarm-name aws-infra-stage-cpu-high --state-value ALARM --state-reason Test

# Analyse de sécurité en local (comme dans la CI)
pip install checkov
checkov -d . --framework terraform --compact
```

## Validation

Déployé et testé sur AWS (eu-west-3) :

- Gitea s'installe et se connecte à RDS (SSL) avec la configuration issue du code, un dépôt de test est créé
- Les identifiants PostgreSQL sont récupérés automatiquement depuis AWS Secrets Manager
- La sauvegarde s'exécute via Systems Manager et dépose une archive dans S3
- Les alarmes CloudWatch se déclenchent et les alertes SNS sont reçues par email
- Le backend S3 et le verrouillage du state fonctionnent
- Chaîne CI/CD validée de bout en bout : CI verte sur la PR, plan publié (29 ressources), déploiement après approbation, Gitea accessible, puis destruction par le workflow `destroy`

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

- Pas de HTTPS ni de Load Balancer
- Une seule instance dans une seule zone, RDS sans Multi-AZ (pas de haute disponibilité)
- Code non découpé en modules Terraform
- Rôle IAM de la CI/CD trop large (`AdministratorAccess`) : à remplacer par une politique au moindre privilège
- Pas de test applicatif automatique après le déploiement
- Pas de rotation automatique du mot de passe de la base

## Technologies utilisées

- Terraform, TFLint, Checkov
- GitHub Actions (OIDC)
- AWS EC2, VPC, RDS PostgreSQL, S3, IAM, Secrets Manager, CloudWatch, SNS, Systems Manager
- Docker
- Gitea 1.26
