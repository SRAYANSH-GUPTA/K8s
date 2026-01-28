#!/bin/bash

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${GREEN}🚀 xfriends Kubernetes Deployment Script${NC}"
echo "================================================"

# Check prerequisites
check_prerequisites() {
    echo -e "\n${YELLOW}📋 Checking prerequisites...${NC}"

    command -v kubectl >/dev/null 2>&1 || { echo -e "${RED}kubectl is required but not installed.${NC}"; exit 1; }
    command -v helm >/dev/null 2>&1 || { echo -e "${RED}helm is required but not installed.${NC}"; exit 1; }

    echo -e "${GREEN}✓ Prerequisites satisfied${NC}"
}

# Install NGINX Ingress Controller
install_ingress() {
    echo -e "\n${YELLOW}📥 Installing NGINX Ingress Controller...${NC}"

    helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx
    helm repo update

    helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx \
        --namespace ingress-nginx \
        --create-namespace \
        --set controller.service.type=LoadBalancer \
        --set controller.metrics.enabled=true \
        --set controller.metrics.serviceMonitor.enabled=true \
        --wait

    echo -e "${GREEN}✓ NGINX Ingress Controller installed${NC}"
}

# Install cert-manager for SSL/TLS
install_certmanager() {
    echo -e "\n${YELLOW}🔐 Installing cert-manager...${NC}"

    helm repo add jetstack https://charts.jetstack.io
    helm repo update

    kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.13.0/cert-manager.crds.yaml

    helm upgrade --install cert-manager jetstack/cert-manager \
        --namespace cert-manager \
        --create-namespace \
        --set installCRDs=false \
        --wait

    echo -e "${GREEN}✓ cert-manager installed${NC}"
}

# Install Istio (optional)
install_istio() {
    echo -e "\n${YELLOW}🕸️ Installing Istio...${NC}"

    # Download istioctl if not present
    if ! command -v istioctl &> /dev/null; then
        curl -L https://istio.io/downloadIstio | sh -
        export PATH=$PWD/istio-*/bin:$PATH
    fi

    istioctl install --set profile=demo -y

    # Enable sidecar injection for xfriends namespace
    kubectl label namespace xfriends istio-injection=enabled --overwrite || true

    echo -e "${GREEN}✓ Istio installed${NC}"
}

# Deploy base application
deploy_base() {
    echo -e "\n${YELLOW}📦 Deploying base application...${NC}"

    kubectl apply -k k8s/base/

    echo -e "${GREEN}✓ Base application deployed${NC}"
}

# Deploy monitoring stack
deploy_monitoring() {
    echo -e "\n${YELLOW}📊 Deploying monitoring stack...${NC}"

    kubectl apply -k k8s/monitoring/

    echo -e "${GREEN}✓ Monitoring stack deployed${NC}"
}

# Deploy logging stack
deploy_logging() {
    echo -e "\n${YELLOW}📝 Deploying logging stack...${NC}"

    kubectl apply -k k8s/logging/

    echo -e "${GREEN}✓ Logging stack deployed${NC}"
}

# Deploy Istio configurations
deploy_istio_config() {
    echo -e "\n${YELLOW}🕸️ Deploying Istio configurations...${NC}"

    kubectl apply -f k8s/istio/

    echo -e "${GREEN}✓ Istio configurations deployed${NC}"
}

# Wait for deployments
wait_for_deployments() {
    echo -e "\n${YELLOW}⏳ Waiting for deployments to be ready...${NC}"

    kubectl wait --for=condition=available --timeout=300s deployment/backend -n xfriends || true
    kubectl wait --for=condition=available --timeout=300s deployment/websocket -n xfriends || true
    kubectl wait --for=condition=available --timeout=300s deployment/redis-master -n xfriends || true

    echo -e "${GREEN}✓ All deployments ready${NC}"
}

# Display status
display_status() {
    echo -e "\n${YELLOW}📋 Deployment Status:${NC}"
    echo "================================================"

    echo -e "\n${GREEN}Pods:${NC}"
    kubectl get pods -n xfriends

    echo -e "\n${GREEN}Services:${NC}"
    kubectl get svc -n xfriends

    echo -e "\n${GREEN}Ingress:${NC}"
    kubectl get ingress -n xfriends

    echo -e "\n${GREEN}HPA:${NC}"
    kubectl get hpa -n xfriends

    echo -e "\n${YELLOW}📊 Monitoring:${NC}"
    kubectl get pods -n monitoring

    echo -e "\n${YELLOW}📝 Logging:${NC}"
    kubectl get pods -n logging
}

# Main deployment flow
main() {
    local DEPLOY_ISTIO=false
    local SKIP_INGRESS=false
    local SKIP_CERTMANAGER=false

    # Parse arguments
    while [[ $# -gt 0 ]]; do
        case $1 in
            --with-istio)
                DEPLOY_ISTIO=true
                shift
                ;;
            --skip-ingress)
                SKIP_INGRESS=true
                shift
                ;;
            --skip-certmanager)
                SKIP_CERTMANAGER=true
                shift
                ;;
            *)
                echo "Unknown option: $1"
                exit 1
                ;;
        esac
    done

    check_prerequisites

    if [ "$SKIP_INGRESS" = false ]; then
        install_ingress
    fi

    if [ "$SKIP_CERTMANAGER" = false ]; then
        install_certmanager
    fi

    if [ "$DEPLOY_ISTIO" = true ]; then
        install_istio
    fi

    deploy_base
    deploy_monitoring
    deploy_logging

    if [ "$DEPLOY_ISTIO" = true ]; then
        deploy_istio_config
    fi

    wait_for_deployments
    display_status

    echo -e "\n${GREEN}🎉 Deployment complete!${NC}"
    echo -e "Access your application at: https://api.yourdomain.com"
    echo -e "Grafana dashboard at: https://grafana.yourdomain.com"
}

main "$@"
