# Infrastructure AWS avec Terraform : Gitea auto-hébergé

Projet Cloud / DevOps : déploiement en Infrastructure as Code d'une forge Git (Gitea) sur AWS,
avec une base de données managée, des sauvegardes automatiques et une supervision par email.

## Objectifs

- Provisionner toute l'infrastructure avec Terraform, sans ressource créée à la main
- Isoler la base de données dans un réseau privé
- Automatiser l'installation de l'application au démarrage de l'instance (`user_data`)
- Sauvegarder les données et superviser l'instance (S3, CloudWatch, SNS)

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
        S3[("S3 : sauvegardes")]
        CW["CloudWatch : alarme CPU"]
        SNS["SNS : topic d'alertes"]
    end
    EC2 -->|"5432, SSL"| RDS
    EC2 -->|"sauvegarde quotidienne (rôle IAM)"| S3
    CW -->|surveille| EC2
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
| Rôle IAM et instance profile | Droits minimaux : écriture dans `backups/*` du bucket et accès AWS Systems Manager (pas de SSH). |
| S3 avec versioning | Reçoit une sauvegarde quotidienne (cron, 3 h) des données de Gitea. |
| CloudWatch et SNS | Alarme sur le CPU de l'EC2 (> 80 %) qui envoie un email. |

## Choix de sécurité

- Base de données en subnet privé, sans IP publique
- Aucun port SSH ouvert : accès à l'instance par AWS Systems Manager
- Port applicatif limité à une seule IP (variable `admin_cidr`)
- Rôle IAM limité au strict nécessaire
- Aucun secret dans le dépôt : `.gitignore` exclut le state et les fichiers `.tfvars`

## Déploiement

Prérequis : Terraform >= 1.0, AWS CLI configuré, un compte AWS.

```bash
terraform init
cp terraform.tfvars.example terraform.tfvars   # renseigner admin_cidr (x.x.x.x/32) et alert_email
terraform apply                                # le mot de passe RDS est demandé (alphanumérique)
```

Gitea est accessible sur `http://<ec2_public_ip>:3000` (affiché dans les outputs).
Après le `apply`, confirmer l'abonnement SNS reçu par email pour activer les alertes.

## Validation

Déployé et testé sur AWS (eu-west-3) :

- Gitea s'installe et se connecte à RDS (SSL) avec la configuration issue du code, un dépôt de test est créé
- La sauvegarde s'exécute via Systems Manager et dépose une archive dans S3
- L'alarme CloudWatch, déclenchée manuellement, envoie bien l'email SNS

## Limites connues et améliorations possibles

- Le state Terraform est local (pas de backend S3)
- Le mot de passe RDS passe par une variable et se retrouve dans le `user_data` : à remplacer par AWS Secrets Manager
- Le script sauvegarde les fichiers de Gitea, pas la base RDS (pas de snapshots automatiques) ; la restauration n'a pas été testée
- Pas de HTTPS ni de Load Balancer ; une seule instance dans une seule zone (pas de haute disponibilité)
- Une seule alarme (CPU)
- Région et zones de disponibilité codées en dur (eu-west-3), nom du bucket S3 à rendre unique au niveau mondial
- Image `gitea/gitea:latest` non versionnée
- Code non découpé en modules