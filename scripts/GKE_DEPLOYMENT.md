# xfriends - GKE Deployment Guide

## 🚀 Quick Start

```bash
# Set your project ID and domain
export PROJECT_ID="your-gcp-project-id"
export DOMAIN="yourdomain.com"
export REGION="asia-south1"

# Deploy everything
./scripts/deploy-gke.sh deploy
```

---

## 📋 Prerequisites

### 1. GCP Account Setup
- Create a GCP account at https://cloud.google.com
- Enable billing (required for GKE)
- New accounts get **$300 free credits** for 90 days

### 2. Install Tools
```bash
# Install gcloud CLI
curl https://sdk.cloud.google.com | bash
exec -l $SHELL
gcloud init

# Install kubectl
gcloud components install kubectl

# Verify installation
gcloud version
kubectl version --client
```

### 3. Authenticate
```bash
gcloud auth login
gcloud auth application-default login
```

---

## 🏗️ Architecture on GCP

```
                                    ┌─────────────────────────────────────┐
                                    │            INTERNET                  │
                                    └───────────────┬─────────────────────┘
                                                    │
                                    ┌───────────────▼─────────────────────┐
                                    │     Google Cloud Load Balancer       │
                                    │   (Global HTTP(S) + Cloud Armor)    │
                                    │         + Managed SSL               │
                                    └───────────────┬─────────────────────┘
                                                    │
                        ┌───────────────────────────┼───────────────────────────┐
                        │                           │                           │
                        ▼                           ▼                           ▼
              ┌─────────────────┐       ┌─────────────────┐       ┌─────────────────┐
              │  api.domain.com │       │  ws.domain.com  │       │grafana.domain.com│
              └────────┬────────┘       └────────┬────────┘       └────────┬────────┘
                       │                         │                         │
┌──────────────────────┼─────────────────────────┼─────────────────────────┼──────────────────┐
│                      │        GKE CLUSTER      │                         │                  │
│                      │     (Autopilot/Standard)│                         │                  │
│                      ▼                         ▼                         ▼                  │
│            ┌─────────────────┐       ┌─────────────────┐       ┌─────────────────┐         │
│            │     BACKEND     │       │    WEBSOCKET    │       │     GRAFANA     │         │
│            │   (2-10 pods)   │       │    (2-8 pods)   │       │    (1 pod)      │         │
│            │      HPA        │       │      HPA        │       │                 │         │
│            └────────┬────────┘       └────────┬────────┘       └─────────────────┘         │
│                     │                         │                                             │
│                     └────────────┬────────────┘                                             │
│                                  │                                                          │
│                        ┌─────────▼─────────┐                                               │
│                        │       REDIS       │                                               │
│                        │  (Master + Replica)│                                               │
│                        └───────────────────┘                                               │
│                                                                                             │
│  ┌──────────────────────────────────────────────────────────────────────────────────────┐  │
│  │                              MONITORING NAMESPACE                                      │  │
│  │    ┌──────────────┐    ┌──────────────┐    ┌──────────────┐                          │  │
│  │    │  Prometheus  │    │   Grafana    │    │     Loki     │                          │  │
│  │    └──────────────┘    └──────────────┘    └──────────────┘                          │  │
│  └──────────────────────────────────────────────────────────────────────────────────────┘  │
└─────────────────────────────────────────────────────────────────────────────────────────────┘
                                              │
                        ┌─────────────────────┼─────────────────────┐
                        │                     │                     │
                        ▼                     ▼                     ▼
              ┌─────────────────┐   ┌─────────────────┐   ┌─────────────────┐
              │   Cloud SQL     │   │  MongoDB Atlas  │   │  Secret Manager │
              │  (PostgreSQL)   │   │                 │   │                 │
              └─────────────────┘   └─────────────────┘   └─────────────────┘
```

---

## 💰 GCP Cost Estimation

### Free Tier (First 90 days with $300 credits)
| Resource | Free Tier | Our Usage | Monthly Cost After |
|----------|-----------|-----------|-------------------|
| GKE Control Plane | Free (1 zonal cluster) | 1 cluster | $0 |
| e2-medium nodes | N/A | 2 nodes | ~$50 |
| Load Balancer | 5 rules free | 1 LB | ~$18 |
| Cloud Armor | N/A | Basic | ~$5 |
| Egress | 1 GB/month | ~10 GB | ~$1 |
| **Total** | | | **~$74/month** |

### Cost Optimization Tips
1. Use **Preemptible VMs** for non-prod: 60-91% cheaper
2. Use **Committed Use Discounts**: up to 57% off
3. Use **GKE Autopilot**: pay only for pods, not nodes
4. Scale down at night with scheduled scaling

---

## 📦 Step-by-Step Deployment

### Step 1: Create GCP Project
```bash
# Create new project
gcloud projects create xfriends-prod --name="xfriends Production"

# Set as default
gcloud config set project xfriends-prod

# Link billing account
gcloud beta billing projects link xfriends-prod --billing-account=BILLING_ACCOUNT_ID
```

### Step 2: Enable APIs
```bash
gcloud services enable \
    container.googleapis.com \
    compute.googleapis.com \
    certificatemanager.googleapis.com \
    secretmanager.googleapis.com \
    sqladmin.googleapis.com
```

### Step 3: Create GKE Cluster
```bash
# Standard cluster (more control)
gcloud container clusters create xfriends-cluster \
    --zone=asia-south1-a \
    --num-nodes=2 \
    --machine-type=e2-medium \
    --enable-autoscaling \
    --min-nodes=1 \
    --max-nodes=5 \
    --workload-pool=xfriends-prod.svc.id.goog

# OR Autopilot (simpler, pay-per-pod)
gcloud container clusters create-auto xfriends-cluster \
    --region=asia-south1
```

### Step 4: Reserve Static IP
```bash
gcloud compute addresses create xfriends-ip --global

# Get the IP
gcloud compute addresses describe xfriends-ip --global --format='value(address)'
# Example output: 34.120.123.45
```

### Step 5: Configure DNS
Add these A records to your domain:
```
api.yourdomain.com    -> 34.120.123.45
ws.yourdomain.com     -> 34.120.123.45
grafana.yourdomain.com -> 34.120.123.45
```

### Step 6: Deploy Application
```bash
# Get cluster credentials
gcloud container clusters get-credentials xfriends-cluster --zone=asia-south1-a

# Update domain in manifests
export DOMAIN="yourdomain.com"
sed -i "s/yourdomain.com/$DOMAIN/g" k8s/gke/*.yaml

# Deploy with kustomize
kubectl apply -k k8s/gke/

# Or use the script
./scripts/deploy-gke.sh deploy
```

### Step 7: Create Secrets
```bash
kubectl create secret generic xfriends-secrets \
    --namespace=xfriends \
    --from-literal=POSTGRES_URI="postgresql://user:pass@host:5432/db" \
    --from-literal=MONGO_URI="mongodb+srv://..." \
    --from-literal=JWT_SECRET="your-jwt-secret" \
    --from-literal=REDIS_PASSWORD="redis-password" \
    --from-literal=MIC_SECRET_KEY="mic-secret"
```

### Step 8: Verify Deployment
```bash
# Check pods
kubectl get pods -n xfriends

# Check services
kubectl get svc -n xfriends

# Check ingress (wait for IP)
kubectl get ingress -n xfriends

# Check SSL certificate (takes 15-30 minutes)
kubectl describe managedcertificate xfriends-certificate -n xfriends
```

---

## 🔒 GKE-Specific Features

### 1. Managed SSL Certificates
GKE automatically provisions and renews SSL certificates via Google-managed certificates:
```yaml
apiVersion: networking.gke.io/v1
kind: ManagedCertificate
metadata:
  name: xfriends-certificate
spec:
  domains:
    - api.yourdomain.com
    - ws.yourdomain.com
```

### 2. Cloud Armor (WAF)
Built-in protection against:
- DDoS attacks
- SQL injection
- XSS attacks
- Rate limiting

```bash
# Create security policy
gcloud compute security-policies create xfriends-policy

# Add rate limiting
gcloud compute security-policies rules create 1000 \
    --security-policy=xfriends-policy \
    --action=throttle \
    --rate-limit-threshold-count=100 \
    --rate-limit-threshold-interval-sec=60
```

### 3. Workload Identity
Secure way to access GCP services without service account keys:
```yaml
metadata:
  annotations:
    iam.gke.io/gcp-service-account: app@project.iam.gserviceaccount.com
```

### 4. Container-native Load Balancing
NEG (Network Endpoint Groups) for direct pod-to-LB communication:
```yaml
annotations:
  cloud.google.com/neg: '{"ingress": true}'
```

---

## 📊 Monitoring on GCP

### Built-in Cloud Monitoring
GKE integrates with Google Cloud Operations (formerly Stackdriver):
```bash
# View in console
https://console.cloud.google.com/monitoring
```

### Custom Prometheus + Grafana
We deploy our own stack for:
- Custom application metrics
- Grafana dashboards
- Alerting rules

Access Grafana:
```bash
# Port forward locally
kubectl port-forward svc/grafana 3000:3000 -n monitoring

# Or via ingress
https://grafana.yourdomain.com
```

---

## 🔧 Useful Commands

```bash
# Get cluster credentials
gcloud container clusters get-credentials xfriends-cluster --zone=asia-south1-a

# View logs
kubectl logs -f deployment/backend -n xfriends

# Scale deployment
kubectl scale deployment/backend --replicas=5 -n xfriends

# Check HPA
kubectl get hpa -n xfriends

# Describe pod issues
kubectl describe pod <pod-name> -n xfriends

# View events
kubectl get events -n xfriends --sort-by='.lastTimestamp'

# Execute into pod
kubectl exec -it deployment/backend -n xfriends -- /bin/sh

# View resource usage
kubectl top pods -n xfriends
kubectl top nodes
```

---

## 🚨 Troubleshooting

### SSL Certificate Stuck in "Provisioning"
1. Verify DNS is pointing to the static IP
2. Wait up to 30 minutes
3. Check certificate status:
```bash
kubectl describe managedcertificate xfriends-certificate -n xfriends
```

### Pods Not Starting
```bash
# Check events
kubectl describe pod <pod-name> -n xfriends

# Check logs
kubectl logs <pod-name> -n xfriends --previous
```

### Load Balancer Not Working
```bash
# Check backend health
gcloud compute backend-services get-health <backend-service-name> --global

# Check ingress
kubectl describe ingress xfriends-ingress -n xfriends
```

### WebSocket Connection Drops
1. Verify BackendConfig timeout is set to 86400 (24h)
2. Check session affinity is enabled
3. Verify Cloud Armor isn't blocking

---

## 🧹 Cleanup

```bash
# Delete cluster
gcloud container clusters delete xfriends-cluster --zone=asia-south1-a

# Delete static IP
gcloud compute addresses delete xfriends-ip --global

# Delete security policy
gcloud compute security-policies delete xfriends-security-policy

# Or use the script
./scripts/deploy-gke.sh cleanup
```

---

## 📁 GKE-Specific Files

| File | Purpose |
|------|---------|
| [k8s/gke/ingress.yaml](k8s/gke/ingress.yaml) | GKE Ingress + Managed Certificates |
| [k8s/gke/cloud-armor.yaml](k8s/gke/cloud-armor.yaml) | Cloud Armor security policy |
| [k8s/gke/workload-identity.yaml](k8s/gke/workload-identity.yaml) | Workload Identity setup |
| [k8s/gke/kustomization.yaml](k8s/gke/kustomization.yaml) | Kustomize for GKE |
| [scripts/deploy-gke.sh](scripts/deploy-gke.sh) | One-click deployment script |

---

## 🎯 Interview Talking Points

1. **Why GKE over EKS/AKS?**
   - Best K8s experience (Google created K8s)
   - Free control plane for zonal clusters
   - GKE Autopilot for serverless K8s
   - Native integration with Cloud Armor, Cloud CDN

2. **GKE-Specific Features Used:**
   - Managed SSL certificates (auto-renewal)
   - Container-native load balancing (NEG)
   - Workload Identity (keyless auth)
   - Cloud Armor (WAF + DDoS)
   - Autoscaling (cluster + pod)

3. **Cost Optimization:**
   - Preemptible nodes for dev
   - Committed use discounts
   - Autopilot for pay-per-pod
   - Spot VMs for batch workloads

---

**Happy Deploying! 🚀**
