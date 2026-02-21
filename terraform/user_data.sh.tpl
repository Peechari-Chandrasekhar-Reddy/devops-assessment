#!/bin/bash
set -eux
exec > >(tee /var/log/user-data.log | logger -t user-data) 2>&1
echo "=== Bootstrap: $(date -u) ==="
yum update -y
amazon-linux-extras install docker -y
systemctl enable docker && systemctl start docker
curl -SL https://github.com/docker/compose/releases/download/v2.27.1/docker-compose-linux-x86_64 \
  -o /usr/local/bin/docker-compose && chmod +x /usr/local/bin/docker-compose
aws ecr get-login-password --region ${region} \
  | docker login --username AWS --password-stdin ${ecr_base}
mkdir -p /opt/app
cat > /opt/app/docker-compose.yml << 'COMPOSE'
version: "3.8"
services:
  service-a:
    image: ${ecr_base}/service-a:v2
    container_name: service-a
    restart: unless-stopped
    ports: ["5000:5000"]
    environment: [APP_ENV=production, PORT=5000]
    healthcheck:
      test: ["CMD","curl","-f","http://localhost:5000/health"]
      interval: 30s
      timeout: 5s
      retries: 3
      start_period: 15s
  service-b:
    image: ${ecr_base}/service-b:v1
    container_name: service-b
    restart: unless-stopped
    ports: ["5001:5001"]
    environment: [APP_ENV=production, PORT=5001]
    healthcheck:
      test: ["CMD","curl","-f","http://localhost:5001/health"]
      interval: 30s
      timeout: 5s
      retries: 3
      start_period: 15s
COMPOSE
cd /opt/app && docker-compose pull && docker-compose up -d
echo "=== Bootstrap complete: $(date -u) ==="
