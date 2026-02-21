#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# scripts/push_to_ecr.sh  —  Build & push both images to ECR (us-east-1)
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

ACCOUNT="380029909250"
REGION="us-east-1"
ECR_BASE="${ACCOUNT}.dkr.ecr.${REGION}.amazonaws.com"

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
step() { echo -e "\n${YELLOW}▶ $*${NC}"; }
ok()   { echo -e "${GREEN}✔ $*${NC}"; }

step "Authenticating Docker → ECR..."
aws ecr get-login-password --region "${REGION}" \
  | docker login --username AWS --password-stdin "${ECR_BASE}"
ok "Authenticated"

# service-a  (tag v2 to match what's already in ECR)
step "Building service-a..."
docker build -t service-a:v2 ./service-a
docker tag service-a:v2 "${ECR_BASE}/service-a:v2"
docker tag service-a:v2 "${ECR_BASE}/service-a:latest"
docker push "${ECR_BASE}/service-a:v2"
docker push "${ECR_BASE}/service-a:latest"
ok "service-a pushed"

# service-b  (tag v1 to match what's already in ECR)
step "Building service-b..."
docker build -t service-b:v1 ./service-b
docker tag service-b:v1 "${ECR_BASE}/service-b:v1"
docker tag service-b:v1 "${ECR_BASE}/service-b:latest"
docker push "${ECR_BASE}/service-b:v1"
docker push "${ECR_BASE}/service-b:latest"
ok "service-b pushed"

echo ""
echo "ECR images:"
echo "  ${ECR_BASE}/service-a:v2"
echo "  ${ECR_BASE}/service-b:v1"
