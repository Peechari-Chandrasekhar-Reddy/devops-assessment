#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# scripts/deploy_ec2.sh
#
# Run on EACH EC2 instance to start both services via docker-compose.
# Pipe via SSH:
#   ssh -i ~/platformecr.pem ubuntu@54.173.73.185 "bash -s" < scripts/deploy_ec2.sh
#   ssh -i ~/platformecr.pem ubuntu@34.235.116.70 "bash -s" < scripts/deploy_ec2.sh
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

ACCOUNT="380029909250"
REGION="us-east-1"
ECR_BASE="${ACCOUNT}.dkr.ecr.${REGION}.amazonaws.com"

echo "=== Deploying on $(hostname) — $(date -u) ==="

# Install docker-compose if missing
if ! command -v docker-compose &>/dev/null; then
  echo "Installing docker-compose..."
  sudo curl -SL \
    "https://github.com/docker/compose/releases/download/v2.27.1/docker-compose-linux-x86_64" \
    -o /usr/local/bin/docker-compose
  sudo chmod +x /usr/local/bin/docker-compose
fi

# ECR login
aws ecr get-login-password --region "${REGION}" \
  | docker login --username AWS --password-stdin "${ECR_BASE}"

# Stop existing containers
docker stop service-a service-b 2>/dev/null || true
docker rm   service-a service-b 2>/dev/null || true

# Write docker-compose.yml
mkdir -p ~/app
cat > ~/app/docker-compose.yml << COMPOSE
version: "3.8"
services:
  service-a:
    image: ${ECR_BASE}/service-a:v2
    container_name: service-a
    restart: unless-stopped
    ports:
      - "5000:5000"
    environment:
      - APP_ENV=production
      - PORT=5000
    healthcheck:
      test: ["CMD", "curl", "-f", "http://localhost:5000/health"]
      interval: 30s
      timeout: 5s
      retries: 3
      start_period: 15s

  service-b:
    image: ${ECR_BASE}/service-b:v1
    container_name: service-b
    restart: unless-stopped
    ports:
      - "5001:5001"
    environment:
      - APP_ENV=production
      - PORT=5001
    healthcheck:
      test: ["CMD", "curl", "-f", "http://localhost:5001/health"]
      interval: 30s
      timeout: 5s
      retries: 3
      start_period: 15s
COMPOSE

cd ~/app
docker-compose pull
docker-compose up -d

sleep 8
echo ""
echo "=== docker ps ==="
docker ps

echo ""
echo "=== Health checks ==="
curl -s http://localhost:5000/health && echo ""
curl -s http://localhost:5001/health && echo ""

echo "=== Done: $(hostname) ==="
