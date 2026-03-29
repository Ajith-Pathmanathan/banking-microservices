# Kubernetes Deployment

## Overview

This document covers the Kubernetes deployment configuration for the banking microservices system in a production environment.

---

## Namespace Configuration

```yaml
# infrastructure/kubernetes/namespace.yaml
apiVersion: v1
kind: Namespace
metadata:
  name: banking
  labels:
    name: banking
    environment: production
---
apiVersion: v1
kind: ResourceQuota
metadata:
  name: banking-quota
  namespace: banking
spec:
  hard:
    requests.cpu: "50"
    requests.memory: "100Gi"
    limits.cpu: "100"
    limits.memory: "200Gi"
    pods: "100"
```

---

## Service Deployments

### Ledger Service

```yaml
# infrastructure/kubernetes/ledger-service/deployment.yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: ledger-service
  namespace: banking
  labels:
    app: ledger-service
    version: v1
spec:
  replicas: 3
  selector:
    matchLabels:
      app: ledger-service
  strategy:
    type: RollingUpdate
    rollingUpdate:
      maxSurge: 1
      maxUnavailable: 0
  template:
    metadata:
      labels:
        app: ledger-service
        version: v1
      annotations:
        prometheus.io/scrape: "true"
        prometheus.io/port: "8003"
        prometheus.io/path: "/metrics"
    spec:
      serviceAccountName: ledger-service
      securityContext:
        runAsNonRoot: true
        runAsUser: 1000
        fsGroup: 1000
      containers:
        - name: ledger-service
          image: yourbank/ledger-service:1.0.0
          imagePullPolicy: Always
          ports:
            - name: http
              containerPort: 8003
              protocol: TCP
            - name: grpc
              containerPort: 50053
              protocol: TCP
          env:
            - name: DATABASE_URL
              valueFrom:
                secretKeyRef:
                  name: ledger-secrets
                  key: database-url
            - name: REDIS_URL
              valueFrom:
                secretKeyRef:
                  name: ledger-secrets
                  key: redis-url
            - name: KAFKA_BROKERS
              valueFrom:
                configMapKeyRef:
                  name: kafka-config
                  key: bootstrap-servers
            - name: OTEL_EXPORTER_OTLP_ENDPOINT
              value: "http://jaeger-collector.observability:4317"
          resources:
            requests:
              memory: "256Mi"
              cpu: "250m"
            limits:
              memory: "512Mi"
              cpu: "500m"
          livenessProbe:
            httpGet:
              path: /health
              port: http
            initialDelaySeconds: 15
            periodSeconds: 20
            timeoutSeconds: 5
            failureThreshold: 3
          readinessProbe:
            httpGet:
              path: /ready
              port: http
            initialDelaySeconds: 5
            periodSeconds: 10
            timeoutSeconds: 3
            failureThreshold: 3
          volumeMounts:
            - name: config
              mountPath: /app/config
              readOnly: true
      volumes:
        - name: config
          configMap:
            name: ledger-config
      affinity:
        podAntiAffinity:
          preferredDuringSchedulingIgnoredDuringExecution:
            - weight: 100
              podAffinityTerm:
                labelSelector:
                  matchExpressions:
                    - key: app
                      operator: In
                      values:
                        - ledger-service
                topologyKey: kubernetes.io/hostname
      topologySpreadConstraints:
        - maxSkew: 1
          topologyKey: topology.kubernetes.io/zone
          whenUnsatisfiable: ScheduleAnyway
          labelSelector:
            matchLabels:
              app: ledger-service
---
apiVersion: v1
kind: Service
metadata:
  name: ledger-service
  namespace: banking
  labels:
    app: ledger-service
spec:
  type: ClusterIP
  ports:
    - name: http
      port: 8003
      targetPort: http
    - name: grpc
      port: 50053
      targetPort: grpc
  selector:
    app: ledger-service
---
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: ledger-service-hpa
  namespace: banking
spec:
  scaleTargetRef:
    apiVersion: apps/v1
    kind: Deployment
    name: ledger-service
  minReplicas: 3
  maxReplicas: 10
  metrics:
    - type: Resource
      resource:
        name: cpu
        target:
          type: Utilization
          averageUtilization: 70
    - type: Resource
      resource:
        name: memory
        target:
          type: Utilization
          averageUtilization: 80
  behavior:
    scaleDown:
      stabilizationWindowSeconds: 300
      policies:
        - type: Percent
          value: 10
          periodSeconds: 60
    scaleUp:
      stabilizationWindowSeconds: 0
      policies:
        - type: Percent
          value: 100
          periodSeconds: 15
        - type: Pods
          value: 4
          periodSeconds: 15
      selectPolicy: Max
---
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: ledger-service-pdb
  namespace: banking
spec:
  minAvailable: 2
  selector:
    matchLabels:
      app: ledger-service
```

### IAM Service (Spring Boot)

```yaml
# infrastructure/kubernetes/iam-service/deployment.yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: iam-service
  namespace: banking
  labels:
    app: iam-service
spec:
  replicas: 3
  selector:
    matchLabels:
      app: iam-service
  template:
    metadata:
      labels:
        app: iam-service
      annotations:
        prometheus.io/scrape: "true"
        prometheus.io/port: "8001"
        prometheus.io/path: "/actuator/prometheus"
    spec:
      serviceAccountName: iam-service
      containers:
        - name: iam-service
          image: yourbank/iam-service:1.0.0
          ports:
            - name: http
              containerPort: 8001
            - name: grpc
              containerPort: 50051
          env:
            - name: SPRING_PROFILES_ACTIVE
              value: "kubernetes,production"
            - name: SPRING_DATASOURCE_URL
              valueFrom:
                secretKeyRef:
                  name: iam-secrets
                  key: database-url
            - name: SPRING_DATASOURCE_USERNAME
              valueFrom:
                secretKeyRef:
                  name: iam-secrets
                  key: database-username
            - name: SPRING_DATASOURCE_PASSWORD
              valueFrom:
                secretKeyRef:
                  name: iam-secrets
                  key: database-password
            - name: JWT_PRIVATE_KEY
              valueFrom:
                secretKeyRef:
                  name: jwt-keys
                  key: private-key
            - name: JWT_PUBLIC_KEY
              valueFrom:
                secretKeyRef:
                  name: jwt-keys
                  key: public-key
            - name: JAVA_OPTS
              value: "-XX:+UseContainerSupport -XX:MaxRAMPercentage=75.0 -XX:+UseG1GC -XX:+UseStringDeduplication"
          resources:
            requests:
              memory: "512Mi"
              cpu: "500m"
            limits:
              memory: "1Gi"
              cpu: "1000m"
          livenessProbe:
            httpGet:
              path: /actuator/health/liveness
              port: http
            initialDelaySeconds: 60
            periodSeconds: 20
          readinessProbe:
            httpGet:
              path: /actuator/health/readiness
              port: http
            initialDelaySeconds: 30
            periodSeconds: 10
---
apiVersion: v1
kind: Service
metadata:
  name: iam-service
  namespace: banking
spec:
  type: ClusterIP
  ports:
    - name: http
      port: 8001
      targetPort: http
    - name: grpc
      port: 50051
      targetPort: grpc
  selector:
    app: iam-service
```

---

## API Gateway with Ingress

```yaml
# infrastructure/kubernetes/api-gateway/ingress.yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: banking-ingress
  namespace: banking
  annotations:
    kubernetes.io/ingress.class: nginx
    nginx.ingress.kubernetes.io/ssl-redirect: "true"
    nginx.ingress.kubernetes.io/proxy-body-size: "10m"
    nginx.ingress.kubernetes.io/proxy-read-timeout: "60"
    nginx.ingress.kubernetes.io/proxy-send-timeout: "60"
    cert-manager.io/cluster-issuer: "letsencrypt-prod"
    nginx.ingress.kubernetes.io/rate-limit: "100"
    nginx.ingress.kubernetes.io/rate-limit-window: "1m"
spec:
  tls:
    - hosts:
        - api.yourbank.com
      secretName: banking-tls
  rules:
    - host: api.yourbank.com
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: api-gateway
                port:
                  number: 8000
```

---

## Secrets Management

```yaml
# infrastructure/kubernetes/secrets/external-secrets.yaml
apiVersion: external-secrets.io/v1beta1
kind: ExternalSecret
metadata:
  name: ledger-secrets
  namespace: banking
spec:
  refreshInterval: 1h
  secretStoreRef:
    kind: ClusterSecretStore
    name: vault-backend
  target:
    name: ledger-secrets
    creationPolicy: Owner
  data:
    - secretKey: database-url
      remoteRef:
        key: secret/data/banking/ledger
        property: database_url
    - secretKey: redis-url
      remoteRef:
        key: secret/data/banking/ledger
        property: redis_url
---
apiVersion: external-secrets.io/v1beta1
kind: ExternalSecret
metadata:
  name: jwt-keys
  namespace: banking
spec:
  refreshInterval: 24h
  secretStoreRef:
    kind: ClusterSecretStore
    name: vault-backend
  target:
    name: jwt-keys
    creationPolicy: Owner
  data:
    - secretKey: private-key
      remoteRef:
        key: secret/data/banking/jwt
        property: private_key
    - secretKey: public-key
      remoteRef:
        key: secret/data/banking/jwt
        property: public_key
```

---

## Network Policies

```yaml
# infrastructure/kubernetes/network-policies/default-deny.yaml
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny-all
  namespace: banking
spec:
  podSelector: {}
  policyTypes:
    - Ingress
    - Egress
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-api-gateway
  namespace: banking
spec:
  podSelector:
    matchLabels:
      app: api-gateway
  policyTypes:
    - Ingress
    - Egress
  ingress:
    - from:
        - namespaceSelector:
            matchLabels:
              name: ingress-nginx
      ports:
        - protocol: TCP
          port: 8000
  egress:
    - to:
        - podSelector:
            matchLabels:
              app: iam-service
        - podSelector:
            matchLabels:
              app: account-service
        - podSelector:
            matchLabels:
              app: ledger-service
        - podSelector:
            matchLabels:
              app: transaction-service
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-ledger-service
  namespace: banking
spec:
  podSelector:
    matchLabels:
      app: ledger-service
  policyTypes:
    - Ingress
    - Egress
  ingress:
    - from:
        - podSelector:
            matchLabels:
              app: api-gateway
        - podSelector:
            matchLabels:
              app: transaction-service
      ports:
        - protocol: TCP
          port: 8003
        - protocol: TCP
          port: 50053
  egress:
    - to:
        - namespaceSelector:
            matchLabels:
              name: database
      ports:
        - protocol: TCP
          port: 5432
    - to:
        - namespaceSelector:
            matchLabels:
              name: cache
      ports:
        - protocol: TCP
          port: 6379
    - to:
        - namespaceSelector:
            matchLabels:
              name: kafka
      ports:
        - protocol: TCP
          port: 9092
```

---

## ConfigMaps

```yaml
# infrastructure/kubernetes/config/kafka-config.yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: kafka-config
  namespace: banking
data:
  bootstrap-servers: "kafka-0.kafka.kafka.svc.cluster.local:9092,kafka-1.kafka.kafka.svc.cluster.local:9092,kafka-2.kafka.kafka.svc.cluster.local:9092"
  schema-registry-url: "http://schema-registry.kafka.svc.cluster.local:8081"
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: ledger-config
  namespace: banking
data:
  config.yaml: |
    server:
      port: 8003
      grpc_port: 50053
    
    logging:
      level: info
      format: json
    
    metrics:
      enabled: true
      path: /metrics
    
    tracing:
      enabled: true
      service_name: ledger-service
      sampling_rate: 0.1
```

---

## Service Mesh (Istio)

```yaml
# infrastructure/kubernetes/istio/virtual-service.yaml
apiVersion: networking.istio.io/v1beta1
kind: VirtualService
metadata:
  name: ledger-service
  namespace: banking
spec:
  hosts:
    - ledger-service
  http:
    - match:
        - headers:
            x-api-version:
              exact: "v2"
      route:
        - destination:
            host: ledger-service
            subset: v2
    - route:
        - destination:
            host: ledger-service
            subset: v1
          weight: 90
        - destination:
            host: ledger-service
            subset: v2
          weight: 10
---
apiVersion: networking.istio.io/v1beta1
kind: DestinationRule
metadata:
  name: ledger-service
  namespace: banking
spec:
  host: ledger-service
  trafficPolicy:
    connectionPool:
      tcp:
        maxConnections: 100
      http:
        h2UpgradePolicy: UPGRADE
        http1MaxPendingRequests: 100
        http2MaxRequests: 1000
    loadBalancer:
      simple: LEAST_REQUEST
    outlierDetection:
      consecutive5xxErrors: 5
      interval: 10s
      baseEjectionTime: 30s
      maxEjectionPercent: 50
  subsets:
    - name: v1
      labels:
        version: v1
    - name: v2
      labels:
        version: v2
```

---

## Deployment Scripts

```bash
#!/bin/bash
# scripts/deploy.sh

set -e

NAMESPACE="banking"
VERSION=${1:-"latest"}

echo "Deploying banking services version: $VERSION"

# Apply namespace and RBAC
kubectl apply -f infrastructure/kubernetes/namespace.yaml
kubectl apply -f infrastructure/kubernetes/rbac/

# Apply secrets (from external secrets operator)
kubectl apply -f infrastructure/kubernetes/secrets/

# Apply configmaps
kubectl apply -f infrastructure/kubernetes/config/

# Deploy services in order
echo "Deploying IAM Service..."
kubectl set image deployment/iam-service iam-service=yourbank/iam-service:$VERSION -n $NAMESPACE || \
kubectl apply -f infrastructure/kubernetes/iam-service/

echo "Deploying Account Service..."
kubectl set image deployment/account-service account-service=yourbank/account-service:$VERSION -n $NAMESPACE || \
kubectl apply -f infrastructure/kubernetes/account-service/

echo "Deploying Ledger Service..."
kubectl set image deployment/ledger-service ledger-service=yourbank/ledger-service:$VERSION -n $NAMESPACE || \
kubectl apply -f infrastructure/kubernetes/ledger-service/

echo "Deploying Transaction Service..."
kubectl set image deployment/transaction-service transaction-service=yourbank/transaction-service:$VERSION -n $NAMESPACE || \
kubectl apply -f infrastructure/kubernetes/transaction-service/

# Wait for rollout
kubectl rollout status deployment/iam-service -n $NAMESPACE
kubectl rollout status deployment/account-service -n $NAMESPACE
kubectl rollout status deployment/ledger-service -n $NAMESPACE
kubectl rollout status deployment/transaction-service -n $NAMESPACE

echo "Deployment complete!"
```

---

## Health Monitoring

```yaml
# infrastructure/kubernetes/monitoring/service-monitor.yaml
apiVersion: monitoring.coreos.com/v1
kind: ServiceMonitor
metadata:
  name: banking-services
  namespace: banking
  labels:
    team: banking
spec:
  selector:
    matchLabels:
      app.kubernetes.io/part-of: banking
  endpoints:
    - port: http
      path: /metrics
      interval: 15s
  namespaceSelector:
    matchNames:
      - banking
```

