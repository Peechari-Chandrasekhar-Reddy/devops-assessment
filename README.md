# DevOps Assessment — Containerised Microservices on AWS

> **Candidate:** Peechari Chandrasekhar Reddy  
> **Region:** `us-east-1` (N. Virginia)  
> **Stack:** Python · Flask · Docker · Amazon ECR · EC2 · ALB · Auto Scaling · Terraform

---

## Architecture

```
                     ┌────────────────────────────────────────────────────┐
                     │                   AWS  us-east-1                    │
                     │                                                      │
  Internet           │   ┌──────────────────────────────────────────────┐  │
     │               │   │        Application Load Balancer              │  │
     └──── :80 ──────┼──►│  platform-alb-1795714639.us-east-1.elb.      │  │
                     │   │  amazonaws.com                                │  │
                     │   │                                               │  │
                     │   │  Path routing:                                │  │
                     │   │    /service-b/*  ──►  Target Group B (:5001)  │  │
                     │   │    default       ──►  Target Group A (:5000)  │  │
                     │   └──────────────┬───────────────────────────────┘  │
                     │                  │                                   │
                     │      ┌───────────┴────────────┐                     │
                     │      │                         │                     │
                     │  ┌───▼──────────────┐  ┌──────▼────────────┐       │
                     │  │  poc-service-a1  │  │  poc-service-b1   │       │
                     │  │  54.173.73.185   │  │  34.235.116.70    │       │
                     │  │  t3.micro        │  │  t3.micro         │  ◄── Auto Scaling Group
                     │  │                  │  │                   │       min=2, max=4
                     │  │  ┌────────────┐  │  │  ┌────────────┐  │       │
                     │  │  │ service-a  │  │  │  │ service-a  │  │       │
                     │  │  │  :5000     │  │  │  │  :5000     │  │       │
                     │  │  ├────────────┤  │  │  ├────────────┤  │       │
                     │  │  │ service-b  │  │  │  │ service-b  │  │       │
                     │  │  │  :5001     │  │  │  │  :5001     │  │       │
                     │  │  └────────────┘  │  │  └────────────┘  │       │
                     │  └──────────────────┘  └──────────────────┘       │
                     │              │                    │                 │
                     │              └────────┬───────────┘                 │
                     │                       │ pull on boot                │
                     │              ┌────────▼──────────┐                  │
                     │              │    Amazon ECR      │                  │
                     │              │  service-a:v2      │                  │
                     │              │  service-b:v1      │                  │
                     │              └───────────────────┘                  │
                     └────────────────────────────────────────────────────┘
```

**Key design decisions:**

| Decision | Rationale |
|---|---|
| Both services on every instance | ALB routes by path, not by host — gives redundancy for both services |
| IAM Role for ECR access | No credentials stored on disk — least-privilege via `AmazonEC2ContainerRegistryReadOnly` |
| Security Groups | Ports 5000/5001 accept traffic from ALB SG only; SSH locked to operator IP |
| ELB health checks on ASG | Unhealthy instances are automatically replaced without manual intervention |
| docker-compose on EC2 | Simple, readable service definition; same file used locally and in production |

---

## Repository Structure

```
.
├── service-a/
│   ├── app.py              # Flask app — GET /  /health  /info  (port 5000)
│   ├── requirements.txt    # flask, gunicorn
│   └── Dockerfile          # python:3.12-slim + gunicorn, HEALTHCHECK built-in
├── service-b/
│   ├── app.py              # Flask app — GET /  /health  /info  (port 5001)
│   ├── requirements.txt
│   └── Dockerfile
├── terraform/
│   ├── main.tf             # SGs · IAM · ALB · TGs · Launch Template · ASG · Alarms
│   ├── variables.tf        # All variables with us-east-1 defaults pre-filled
│   ├── outputs.tf          # ALB DNS, ASG name, verify command
│   ├── user_data.sh.tpl    # EC2 bootstrap: Docker → ECR login → compose up
│   └── terraform.tfvars.example
├── scripts/
│   ├── push_to_ecr.sh      # Build → tag → push both images to ECR
│   ├── deploy_ec2.sh       # Bootstrap existing instances via SSH pipe
│   ├── setup_asg.sh        # Create Launch Template + ASG + CloudWatch alarms
│   └── cleanup.sh          # Destroy all resources, confirm no charges
├── docker-compose.yml      # Works locally (build) and on EC2 (ECR pull)
├── verify_endpoints.sh     # Colour-coded health checks, CI-safe exit codes
└── .gitignore
```

---

## AWS Resources (Deployed)

| Resource | Value |
|---|---|
| **Account** | `380029909250` |
| **Region** | `us-east-1` |
| **ECR — service-a** | `380029909250.dkr.ecr.us-east-1.amazonaws.com/service-a:v2` |
| **ECR — service-b** | `380029909250.dkr.ecr.us-east-1.amazonaws.com/service-b:v1` |
| **EC2 — poc-service-a1** | `i-027e685e69005c95f` · `54.173.73.185` · t3.micro |
| **EC2 — poc-service-b1** | `i-03e7edc83879d0740` · `34.235.116.70` · t3.micro |
| **ALB DNS** | `platform-alb-1795714639.us-east-1.elb.amazonaws.com` |
| **VPC** | `vpc-07da99fdd28749a56` |

---

## Deployment Steps

### 1 — Run locally first

```bash
docker-compose up --build

curl http://localhost:5000/health   # {"status":"healthy","service":"service-a"}
curl http://localhost:5001/health   # {"status":"healthy","service":"service-b"}

docker-compose down
```

### 2 — Push images to ECR

```bash
chmod +x scripts/push_to_ecr.sh
./scripts/push_to_ecr.sh
```

### 3 — Deploy to EC2

```bash
chmod +x scripts/deploy_ec2.sh

# Instance 1
ssh -i ~/platformecr.pem ubuntu@54.173.73.185 "bash -s" < scripts/deploy_ec2.sh

# Instance 2
ssh -i ~/platformecr.pem ubuntu@34.235.116.70 "bash -s" < scripts/deploy_ec2.sh
```

Expected `docker ps` on each instance:
```
CONTAINER ID   IMAGE                                          PORTS                    NAMES
xxxxxxxxxxxx   .../service-a:v2    0.0.0.0:5000->5000/tcp    service-a
xxxxxxxxxxxx   .../service-b:v1    0.0.0.0:5001->5001/tcp    service-b
```

### 4 — Deploy with Terraform (IaC — Bonus)

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars
# Edit my_ip with: curl https://checkip.amazonaws.com

terraform init
terraform plan
terraform apply   # ~3 minutes
```

### 5 — Verify

```bash
chmod +x verify_endpoints.sh
./verify_endpoints.sh
```

Expected output:
```
════════════════════════════════════════════════════════
 Endpoint Verification  ·  2026-02-21 03:00:00 UTC
 ALB: platform-alb-1795714639.us-east-1.elb.amazonaws.com
════════════════════════════════════════════════════════

── Service A  (default → :5000) ─────────────────────────
  ✔  service-a  /health — HTTP 200
     {"status":"healthy","service":"service-a"}
  ✔  service-a  / — HTTP 200
  ✔  service-a  /info — HTTP 200

── Service B  (/service-b → :5001) ──────────────────────
  ✔  service-b  /health — HTTP 200
     {"status":"healthy","service":"service-b"}
  ✔  service-b  / — HTTP 200
  ✔  service-b  /info — HTTP 200

════════════════════════════════════════════════════════
 ✔  All checks passed.
════════════════════════════════════════════════════════
```

---

## Bonus — Auto Scaling Group

```bash
chmod +x scripts/setup_asg.sh
./scripts/setup_asg.sh
```

| Parameter | Value |
|---|---|
| Min instances | 2 |
| Desired | 2 |
| Max | 4 |
| Scale-out | CPU > 40% for 5 consecutive minutes → +1 instance |
| Scale-in | CPU < 20% for 10 consecutive minutes → −1 instance |
| Health check | ELB (bad instances auto-replaced) |
| Cooldown | 300 seconds |

The Launch Template User Data bootstraps every new instance: installs Docker, authenticates to ECR, writes `docker-compose.yml`, pulls both images, and starts both services automatically.

**View ASG activity:**
```bash
aws autoscaling describe-scaling-activities \
  --auto-scaling-group-name devops-assessment-asg \
  --region us-east-1 \
  --query 'Activities[*].{Time:StartTime,Status:StatusCode,Cause:Cause}' \
  --output table
```

---

## Cleanup

```bash
chmod +x scripts/cleanup.sh
./scripts/cleanup.sh
```

> ✅ **Confirmed:** All AWS resources destroyed after assessment. No ongoing charges.

---

## Screenshots

| Evidence | Location |
|---|---|
| ECR repositories (service-a, service-b) | `screenshots/ecr-repositories.png` |
| `docker ps` on poc-service-a1 | `screenshots/docker-ps-instance-1.png` |
| `docker ps` on poc-service-b1 | `screenshots/docker-ps-instance-2.png` |
| ALB DNS + curl response | `screenshots/alb-curl-response.png` |
| ASG scale-out evidence | `screenshots/asg-activity.png` |
