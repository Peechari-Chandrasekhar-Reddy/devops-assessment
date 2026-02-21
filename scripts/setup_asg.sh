#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# scripts/setup_asg.sh  —  Launch Template + ASG + CloudWatch alarms
# Run after ALB and target groups exist.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

ACCOUNT="380029909250"
REGION="us-east-1"
ECR_BASE="${ACCOUNT}.dkr.ecr.${REGION}.amazonaws.com"
VPC_ID="vpc-07da99fdd28749a56"
PROJECT="devops-assessment"
KEY_NAME="platformecr"     # your key pair name

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
step() { echo -e "\n${YELLOW}▶ $*${NC}"; }
ok()   { echo -e "${GREEN}✔ $*${NC}"; }

# ── Resolve dependencies ──────────────────────────────────────────────────────
step "Resolving existing resources..."

EC2_SG=$(aws ec2 describe-security-groups \
  --filters "Name=group-name,Values=${PROJECT}-ec2-sg" \
  --query 'SecurityGroups[0].GroupId' --output text --region "${REGION}" 2>/dev/null || echo "")

TG_A=$(aws elbv2 describe-target-groups \
  --names "${PROJECT}-tg-svc-a" \
  --query 'TargetGroups[0].TargetGroupArn' --output text --region "${REGION}" 2>/dev/null || echo "")

TG_B=$(aws elbv2 describe-target-groups \
  --names "${PROJECT}-tg-svc-b" \
  --query 'TargetGroups[0].TargetGroupArn' --output text --region "${REGION}" 2>/dev/null || echo "")

SUBNETS=$(aws ec2 describe-subnets \
  --filters "Name=vpc-id,Values=${VPC_ID}" \
  --query 'Subnets[*].SubnetId' --output text --region "${REGION}")
SUBNET_CSV=$(echo "$SUBNETS" | tr '\t' ',')

AMI_ID=$(aws ec2 describe-images \
  --owners amazon \
  --filters 'Name=name,Values=amzn2-ami-hvm-*-x86_64-gp2' 'Name=state,Values=available' \
  --query 'sort_by(Images,&CreationDate)[-1].ImageId' \
  --output text --region "${REGION}")

IAM_ARN=$(aws iam get-instance-profile \
  --instance-profile-name "ec2-ecr-readonly-profile" \
  --query 'InstanceProfile.Arn' --output text 2>/dev/null || echo "")

ok "AMI: ${AMI_ID} | Subnets: ${SUBNET_CSV}"

# ── User Data ─────────────────────────────────────────────────────────────────
USER_DATA=$(base64 -w0 << SCRIPT
#!/bin/bash
set -eux
yum update -y
amazon-linux-extras install docker -y
systemctl enable docker && systemctl start docker
curl -SL https://github.com/docker/compose/releases/download/v2.27.1/docker-compose-linux-x86_64 \
  -o /usr/local/bin/docker-compose && chmod +x /usr/local/bin/docker-compose
aws ecr get-login-password --region ${REGION} \
  | docker login --username AWS --password-stdin ${ECR_BASE}
mkdir -p /opt/app
cat > /opt/app/docker-compose.yml << 'EOF'
version: "3.8"
services:
  service-a:
    image: ${ECR_BASE}/service-a:v2
    container_name: service-a
    restart: unless-stopped
    ports: ["5000:5000"]
    environment: [APP_ENV=production, PORT=5000]
    healthcheck:
      test: ["CMD","curl","-f","http://localhost:5000/health"]
      interval: 30s
      timeout: 5s
      retries: 3
  service-b:
    image: ${ECR_BASE}/service-b:v1
    container_name: service-b
    restart: unless-stopped
    ports: ["5001:5001"]
    environment: [APP_ENV=production, PORT=5001]
    healthcheck:
      test: ["CMD","curl","-f","http://localhost:5001/health"]
      interval: 30s
      timeout: 5s
      retries: 3
EOF
cd /opt/app && docker-compose pull && docker-compose up -d
SCRIPT
)

# ── Launch Template ───────────────────────────────────────────────────────────
step "Creating Launch Template..."
LT_DATA="{
  \"ImageId\": \"${AMI_ID}\",
  \"InstanceType\": \"t3.micro\",
  \"KeyName\": \"${KEY_NAME}\",
  \"UserData\": \"${USER_DATA}\",
  \"TagSpecifications\": [{
    \"ResourceType\": \"instance\",
    \"Tags\": [{\"Key\":\"Name\",\"Value\":\"${PROJECT}-asg-instance\"},{\"Key\":\"Project\",\"Value\":\"${PROJECT}\"}]
  }]
}"

[[ -n "$EC2_SG" ]] && LT_DATA=$(echo "$LT_DATA" | python3 -c "
import sys,json; d=json.load(sys.stdin)
d['SecurityGroupIds']=['${EC2_SG}']
print(json.dumps(d))")

[[ -n "$IAM_ARN" ]] && LT_DATA=$(echo "$LT_DATA" | python3 -c "
import sys,json; d=json.load(sys.stdin)
d['IamInstanceProfile']={'Arn':'${IAM_ARN}'}
print(json.dumps(d))")

LT_ID=$(aws ec2 create-launch-template \
  --launch-template-name "${PROJECT}-lt" \
  --version-description "v1-docker-compose" \
  --launch-template-data "${LT_DATA}" \
  --region "${REGION}" \
  --query 'LaunchTemplate.LaunchTemplateId' --output text)
ok "Launch Template: ${LT_ID}"

# ── Auto Scaling Group ────────────────────────────────────────────────────────
step "Creating ASG (min=2, desired=2, max=4)..."
TG_ARNS=""
[[ -n "$TG_A" ]] && TG_ARNS="${TG_A}"
[[ -n "$TG_B" ]] && TG_ARNS="${TG_ARNS} ${TG_B}"

aws autoscaling create-auto-scaling-group \
  --auto-scaling-group-name "${PROJECT}-asg" \
  --launch-template "LaunchTemplateId=${LT_ID},Version=\$Latest" \
  --min-size 2 --desired-capacity 2 --max-size 4 \
  --vpc-zone-identifier "${SUBNET_CSV}" \
  ${TG_ARNS:+--target-group-arns $TG_ARNS} \
  --health-check-type ELB \
  --health-check-grace-period 120 \
  --tags "Key=Name,Value=${PROJECT}-asg-instance,PropagateAtLaunch=true" \
  --region "${REGION}"
ok "ASG created"

# ── Scaling Policies ──────────────────────────────────────────────────────────
step "Creating scale-out policy (CPU > 40% × 5 min)..."
OUT_ARN=$(aws autoscaling put-scaling-policy \
  --auto-scaling-group-name "${PROJECT}-asg" \
  --policy-name "${PROJECT}-scale-out" \
  --adjustment-type ChangeInCapacity --scaling-adjustment 1 --cooldown 300 \
  --region "${REGION}" --query PolicyARN --output text)

aws cloudwatch put-metric-alarm \
  --alarm-name "${PROJECT}-cpu-high" \
  --alarm-description "Scale out when avg CPU > 40% for 5 minutes" \
  --metric-name CPUUtilization --namespace AWS/EC2 \
  --statistic Average --period 60 --evaluation-periods 5 \
  --threshold 40 --comparison-operator GreaterThanThreshold \
  --dimensions "Name=AutoScalingGroupName,Value=${PROJECT}-asg" \
  --alarm-actions "${OUT_ARN}" --treat-missing-data notBreaching \
  --region "${REGION}"
ok "Scale-out alarm set"

step "Creating scale-in policy (CPU < 20% × 10 min)..."
IN_ARN=$(aws autoscaling put-scaling-policy \
  --auto-scaling-group-name "${PROJECT}-asg" \
  --policy-name "${PROJECT}-scale-in" \
  --adjustment-type ChangeInCapacity --scaling-adjustment -1 --cooldown 300 \
  --region "${REGION}" --query PolicyARN --output text)

aws cloudwatch put-metric-alarm \
  --alarm-name "${PROJECT}-cpu-low" \
  --alarm-description "Scale in when avg CPU < 20% for 10 minutes" \
  --metric-name CPUUtilization --namespace AWS/EC2 \
  --statistic Average --period 60 --evaluation-periods 10 \
  --threshold 20 --comparison-operator LessThanThreshold \
  --dimensions "Name=AutoScalingGroupName,Value=${PROJECT}-asg" \
  --alarm-actions "${IN_ARN}" --treat-missing-data notBreaching \
  --region "${REGION}"
ok "Scale-in alarm set"

echo ""
echo "══════════════════════════════════════════════════════════"
echo -e "${GREEN}✔  ASG fully provisioned.${NC}"
echo "   Launch Template : ${LT_ID}"
echo "   ASG             : ${PROJECT}-asg  (min=2 desired=2 max=4)"
echo "   Scale-out       : CPU > 40% × 5 min  → +1 instance"
echo "   Scale-in        : CPU < 20% × 10 min → -1 instance"
echo "══════════════════════════════════════════════════════════"
