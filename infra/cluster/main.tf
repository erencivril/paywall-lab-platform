locals {
  app_name  = "paywall-${var.environment}"
  namespace = "paywall-${var.environment}"
}

# ---------------------------------------------------------------------------
# Argo CD
# ---------------------------------------------------------------------------

resource "helm_release" "argocd" {
  name             = "argocd"
  namespace        = "argocd"
  create_namespace = true

  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argo-cd"
  version    = var.argocd_chart_version

  wait    = true
  timeout = 600

  values = [yamlencode({
    # Single user, no SSO, no notifications and no ApplicationSets: leaving
    # them out keeps the install small enough for a CI runner.
    dex           = { enabled = false }
    notifications = { enabled = false }
    applicationSet = {
      replicas = 0
    }
    configs = {
      cm = {
        "timeout.reconciliation" = var.reconciliation_timeout
      }
    }
  })]
}

# ---------------------------------------------------------------------------
# Namespace and secret for the app
#
# The namespace and the Secret are owned by Terraform on purpose. Passwords
# must not be in git, and Argo CD would prune a Secret it does not know about
# only if the Secret were part of its application, which it is not.
# ---------------------------------------------------------------------------

resource "kubernetes_namespace_v1" "app" {
  metadata {
    name = local.namespace
    labels = {
      "pod-security.kubernetes.io/enforce"         = "restricted"
      "pod-security.kubernetes.io/enforce-version" = "latest"
    }
  }
}

resource "random_password" "database" {
  length  = 24
  special = false
}

resource "random_password" "notification_signing" {
  length  = 40
  special = false
}

resource "kubernetes_secret_v1" "app" {
  metadata {
    name      = "paywall-secrets"
    namespace = kubernetes_namespace_v1.app.metadata[0].name
  }

  # The provider base64-encodes these values. They are still stored in
  # plain text in the Terraform state file (see the README).
  data = {
    POSTGRES_PASSWORD           = random_password.database.result
    NOTIFICATION_SIGNING_SECRET = random_password.notification_signing.result
    DATABASE_URL                = "postgres://paywall:${random_password.database.result}@postgres:5432/paywall?sslmode=disable"
  }
}

# ---------------------------------------------------------------------------
# The Argo CD Application that points at this repository
# ---------------------------------------------------------------------------

# kubernetes_manifest would fail at plan time because the Application CRD does
# not exist until the argo-cd chart is installed. The argocd-apps chart renders
# the resource during apply instead.
resource "helm_release" "application" {
  name      = "paywall-apps"
  namespace = helm_release.argocd.namespace

  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = var.argocd_apps_chart_version

  values = [yamlencode({
    applications = {
      (local.app_name) = {
        namespace  = "argocd"
        project    = "default"
        finalizers = ["resources-finalizer.argocd.argoproj.io"]
        source = {
          repoURL        = var.repo_url
          targetRevision = var.target_revision
          path           = "deploy/overlays/${var.environment}"
        }
        destination = {
          server    = "https://kubernetes.default.svc"
          namespace = local.namespace
        }
        syncPolicy = {
          automated = {
            prune    = true
            selfHeal = true
          }
          syncOptions = ["ServerSideApply=true"]
        }
      }
    }
  })]

  depends_on = [kubernetes_secret_v1.app]
}
