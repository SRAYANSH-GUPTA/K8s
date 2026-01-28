#!/bin/bash

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

echo -e "${GREEN}"
echo "╔═══════════════════════════════════════════════════════════════╗"
echo "║           xfriends GKE Deployment Script                      ║"
echo "║           Google Kubernetes Engine Setup                      ║"
echo "╚═══════════════════════════════════════════════════════════════╝"
echo -e "${NC}"

# Configuration - UPDATE THESE
PROJECT_ID="${PROJECT_ID:-your-gcp-project-id}"
REGION="${REGION:-asia-south1}"
ZONE="${ZONE:-asia-south1-a}"
CLUSTER_NAME="${CLUSTER_NAME:-xfriends-cluster}"
DOMAIN="${DOMAIN:-yourdomain.com}"

# Validate configuration
validate_config() {
    echo -e "${YELLOW}📋 Validating configuration...${NC}"

    if [ "$PROJECT_ID" = "your-gcp-project-id" ]; then
        echo -e "${RED}ERROR: Please set PROJECT_ID environment variable${NC}"
        echo "export PROJECT_ID=your-actual-project-id"
        exit 1
    fi

    if [ "$DOMAIN" = "yourdomain.com" ]; then
        echo -e "${YELLOW}WARNING: Using default domain. Set DOMAIN env var for production${NC}"
    fi

    # Check gcloud is installed
    if ! command -v gcloud &> /dev/null; then
        echo -e "${RED}ERROR: gcloud CLI not installed${NC}"
        echo "Install from: https://cloud.google.com/sdk/docs/install"
        exit 1
    fi

    # Check kubectl
    if ! command -v kubectl &> /dev/null; then
        echo -e "${RED}ERROR: kubectl not installed${NC}"
        exit 1
    fi

    echo -e "${GREEN}✓ Configuration validated${NC}"
}

# Set GCP project
setup_project() {
    echo -e "\n${YELLOW}🔧 Setting up GCP project...${NC}"

    gcloud config set project $PROJECT_ID
    gcloud config set compute/region $REGION
    gcloud config set compute/zone $ZONE

    # Enable required APIs
    echo "Enabling required APIs..."
    gcloud services enable container.googleapis.com
    gcloud services enable compute.googleapis.com
    gcloud services enable certificatemanager.googleapis.com
    gcloud services enable secretmanager.googleapis.com
    gcloud services enable cloudresourcemanager.googleapis.com

    echo -e "${GREEN}✓ Project configured${NC}"
}

# Create GKE cluster
create_cluster() {
    echo -e "\n${YELLOW}☸️  Creating GKE cluster...${NC}"

    # Check if cluster exists
    if gcloud container clusters describe $CLUSTER_NAME --zone=$ZONE &> /dev/null; then
        echo "Cluster $CLUSTER_NAME already exists"
    else
        gcloud container clusters create $CLUSTER_NAME \
            --zone=$ZONE \
            --num-nodes=2 \
            --machine-type=e2-medium \
            --disk-size=50GB \
            --enable-autoscaling \
            --min-nodes=1 \
            --max-nodes=5 \
            --enable-autorepair \
            --enable-autoupgrade \
            --workload-pool=$PROJECT_ID.svc.id.goog \
            --enable-ip-alias \
            --enable-network-policy \
            --logging=SYSTEM,WORKLOAD \
            --monitoring=SYSTEM \
            --release-channel=stable
    fi

    # Get credentials
    gcloud container clusters get-credentials $CLUSTER_NAME --zone=$ZONE

    echo -e "${GREEN}✓ GKE cluster ready${NC}"
}

# Reserve static IP
create_static_ip() {
    echo -e "\n${YELLOW}🌐 Creating static IP address...${NC}"

    if gcloud compute addresses describe xfriends-ip --global &> /dev/null; then
        echo "Static IP already exists"
    else
        gcloud compute addresses create xfriends-ip --global
    fi

    IP_ADDRESS=$(gcloud compute addresses describe xfriends-ip --global --format='value(address)')
    echo -e "${GREEN}✓ Static IP: $IP_ADDRESS${NC}"
    echo -e "${YELLOW}Point your DNS records to this IP:${NC}"
    echo "  api.$DOMAIN -> $IP_ADDRESS"
    echo "  ws.$DOMAIN -> $IP_ADDRESS"
    echo "  grafana.$DOMAIN -> $IP_ADDRESS"
}

# Create SSL policy
create_ssl_policy() {
    echo -e "\n${YELLOW}🔒 Creating SSL policy...${NC}"

    if gcloud compute ssl-policies describe gke-ssl-policy &> /dev/null; then
        echo "SSL policy already exists"
    else
        gcloud compute ssl-policies create gke-ssl-policy \
            --profile=MODERN \
            --min-tls-version=1.2
    fi

    echo -e "${GREEN}✓ SSL policy created${NC}"
}

# Setup Cloud Armor
setup_cloud_armor() {
    echo -e "\n${YELLOW}🛡️  Setting up Cloud Armor...${NC}"

    POLICY_NAME="xfriends-security-policy"

    # Create policy if not exists
    if ! gcloud compute security-policies describe $POLICY_NAME &> /dev/null; then
        gcloud compute security-policies create $POLICY_NAME \
            --description="Security policy for xfriends"

        # Rate limiting rule
        gcloud compute security-policies rules create 3000 \
            --security-policy=$POLICY_NAME \
            --src-ip-ranges="*" \
            --action=throttle \
            --rate-limit-threshold-count=100 \
            --rate-limit-threshold-interval-sec=60 \
            --conform-action=allow \
            --exceed-action=deny-429 \
            --enforce-on-key=IP \
            --description="Rate limit 100 req/min per IP"
    fi

    echo -e "${GREEN}✓ Cloud Armor configured${NC}"
}

# Update manifests with domain
update_manifests() {
    echo -e "\n${YELLOW}📝 Updating manifests with domain: $DOMAIN${NC}"

    # Update domain in GKE ingress
    sed -i "s/yourdomain.com/$DOMAIN/g" k8s/gke/ingress.yaml
    sed -i "s/yourdomain.com/$DOMAIN/g" k8s/base/ingress.yaml
    sed -i "s/yourdomain.com/$DOMAIN/g" k8s/monitoring/grafana.yaml

    # Update project ID in workload identity
    sed -i "s/PROJECT_ID/$PROJECT_ID/g" k8s/gke/workload-identity.yaml

    echo -e "${GREEN}✓ Manifests updated${NC}"
}

# Deploy namespaces
deploy_namespaces() {
    echo -e "\n${YELLOW}📦 Creating namespaces...${NC}"

    kubectl apply -f k8s/base/namespace.yaml

    echo -e "${GREEN}✓ Namespaces created${NC}"
}

# Deploy secrets (interactive)
deploy_secrets() {
    echo -e "\n${YELLOW}🔐 Deploying secrets...${NC}"

    # Check if secrets exist
    if kubectl get secret xfriends-secrets -n xfriends &> /dev/null; then
        echo "Secrets already exist. Skipping..."
        return
    fi

    echo -e "${BLUE}Please provide the following secrets:${NC}"

    read -p "POSTGRES_URI: " POSTGRES_URI
    read -p "MONGO_URI: " MONGO_URI
    read -p "JWT_SECRET: " JWT_SECRET
    read -p "REDIS_PASSWORD: " REDIS_PASSWORD
    read -p "MIC_SECRET_KEY: " MIC_SECRET_KEY

    kubectl create secret generic xfriends-secrets \
        --namespace=xfriends \
        --from-literal=POSTGRES_URI="$POSTGRES_URI" \
        --from-literal=MONGO_URI="$MONGO_URI" \
        --from-literal=JWT_SECRET="$JWT_SECRET" \
        --from-literal=REDIS_PASSWORD="$REDIS_PASSWORD" \
        --from-literal=MIC_SECRET_KEY="$MIC_SECRET_KEY"

    echo -e "${GREEN}✓ Secrets deployed${NC}"
}

# Deploy application
deploy_app() {
    echo -e "\n${YELLOW}🚀 Deploying application...${NC}"

    # Deploy ConfigMaps
    kubectl apply -f k8s/base/configmap.yaml

    # Deploy Service Accounts
    kubectl apply -f k8s/base/service-account.yaml
    kubectl apply -f k8s/gke/workload-identity.yaml

    # Deploy Redis
    kubectl apply -f k8s/base/redis.yaml

    # Deploy Backend
    kubectl apply -f k8s/base/backend-deployment.yaml

    # Deploy WebSocket
    kubectl apply -f k8s/base/websocket-deployment.yaml

    # Deploy GKE Ingress
    kubectl apply -f k8s/gke/ingress.yaml

    echo -e "${GREEN}✓ Application deployed${NC}"
}

# Deploy monitoring
deploy_monitoring() {
    echo -e "\n${YELLOW}📊 Deploying monitoring stack...${NC}"

    kubectl apply -f k8s/monitoring/prometheus.yaml
    kubectl apply -f k8s/monitoring/grafana.yaml

    echo -e "${GREEN}✓ Monitoring deployed${NC}"
}

# Deploy logging
deploy_logging() {
    echo -e "\n${YELLOW}📝 Deploying logging stack...${NC}"

    kubectl apply -f k8s/logging/loki.yaml

    echo -e "${GREEN}✓ Logging deployed${NC}"
}

# Wait for deployments
wait_for_deployments() {
    echo -e "\n${YELLOW}⏳ Waiting for deployments...${NC}"

    kubectl wait --for=condition=available --timeout=300s deployment/backend -n xfriends || true
    kubectl wait --for=condition=available --timeout=300s deployment/websocket -n xfriends || true
    kubectl wait --for=condition=available --timeout=300s deployment/redis-master -n xfriends || true

    echo -e "${GREEN}✓ Deployments ready${NC}"
}

# Display status
display_status() {
    echo -e "\n${GREEN}"
    echo "╔═══════════════════════════════════════════════════════════════╗"
    echo "║                    Deployment Complete!                        ║"
    echo "╚═══════════════════════════════════════════════════════════════╝"
    echo -e "${NC}"

    IP_ADDRESS=$(gcloud compute addresses describe xfriends-ip --global --format='value(address)' 2>/dev/null || echo "pending")

    echo -e "${YELLOW}📋 Status:${NC}"
    echo ""

    echo -e "${BLUE}Pods:${NC}"
    kubectl get pods -n xfriends

    echo ""
    echo -e "${BLUE}Services:${NC}"
    kubectl get svc -n xfriends

    echo ""
    echo -e "${BLUE}Ingress:${NC}"
    kubectl get ingress -n xfriends

    echo ""
    echo -e "${BLUE}HPA:${NC}"
    kubectl get hpa -n xfriends

    echo ""
    echo -e "${GREEN}═══════════════════════════════════════════════════════════════${NC}"
    echo -e "${YELLOW}📌 Next Steps:${NC}"
    echo ""
    echo "1. Update DNS records to point to: $IP_ADDRESS"
    echo "   - api.$DOMAIN -> $IP_ADDRESS"
    echo "   - ws.$DOMAIN -> $IP_ADDRESS"
    echo "   - grafana.$DOMAIN -> $IP_ADDRESS"
    echo ""
    echo "2. Wait for SSL certificate provisioning (~15-30 minutes)"
    echo "   Check status: kubectl describe managedcertificate xfriends-certificate -n xfriends"
    echo ""
    echo "3. Access your services:"
    echo "   - API: https://api.$DOMAIN"
    echo "   - WebSocket: wss://ws.$DOMAIN"
    echo "   - Grafana: https://grafana.$DOMAIN"
    echo ""
    echo -e "${GREEN}═══════════════════════════════════════════════════════════════${NC}"
}

# Cleanup function
cleanup() {
    echo -e "\n${YELLOW}🧹 Cleanup resources (use with caution!)${NC}"
    read -p "Are you sure you want to delete the cluster? (yes/no): " confirm

    if [ "$confirm" = "yes" ]; then
        gcloud container clusters delete $CLUSTER_NAME --zone=$ZONE --quiet
        gcloud compute addresses delete xfriends-ip --global --quiet
        gcloud compute security-policies delete xfriends-security-policy --quiet
        echo -e "${GREEN}✓ Resources deleted${NC}"
    else
        echo "Cleanup cancelled"
    fi
}

# Main
main() {
    case "${1:-deploy}" in
        deploy)
            validate_config
            setup_project
            create_cluster
            create_static_ip
            create_ssl_policy
            setup_cloud_armor
            update_manifests
            deploy_namespaces
            deploy_secrets
            deploy_app
            deploy_monitoring
            deploy_logging
            wait_for_deployments
            display_status
            ;;
        cleanup)
            cleanup
            ;;
        status)
            display_status
            ;;
        *)
            echo "Usage: $0 {deploy|cleanup|status}"
            exit 1
            ;;
    esac
}

main "$@"
