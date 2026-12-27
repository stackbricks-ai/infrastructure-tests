terraform {
  required_providers {
    kubernetes = { source = "hashicorp/kubernetes" }
    random     = { source = "hashicorp/random" }
  }
}
provider "kubernetes" { config_path = "/tmp/staging.kubeconfig" }

variable "release" {
  description = "Version of the shop to run"
  type        = string
}

resource "random_password" "db" {
  length  = 24
  special = false
}
resource "kubernetes_namespace_v1" "shop" {
  metadata { name = "shop" }
}
locals { ns = kubernetes_namespace_v1.shop.metadata[0].name }

resource "kubernetes_secret_v1" "db" {
  metadata {
    name      = "db"
    namespace = local.ns
  }
  data = {
    password = random_password.db.result
    url      = "postgresql://postgres:${random_password.db.result}@db:5432/shop"
  }
}
resource "kubernetes_service_v1" "db" {
  metadata {
    name      = "db"
    namespace = local.ns
  }
  spec {
    selector = { app = "db" }
    port { port = 5432 }
  }
}
resource "kubernetes_stateful_set_v1" "db" {
  metadata {
    name      = "db"
    namespace = local.ns
  }
  spec {
    service_name = "db"
    replicas     = 1
    selector { match_labels = { app = "db" } }
    template {
      metadata { labels = { app = "db" } }
      spec {
        container {
          name  = "db"
          image = "postgres:17-alpine"
          env {
            name = "POSTGRES_PASSWORD"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.db.metadata[0].name
                key  = "password"
              }
            }
          }
          env {
            name  = "POSTGRES_DB"
            value = "shop"
          }
          env {
            name  = "PGDATA"
            value = "/data/pg"
          }
          readiness_probe {
            exec { command = ["pg_isready", "-h", "127.0.0.1", "-U", "postgres", "-d", "shop"] }
            period_seconds = 2
          }
          volume_mount {
            name       = "data"
            mount_path = "/data"
          }
          resources { requests = { cpu = "100m", memory = "256Mi" } }
        }
      }
    }
    volume_claim_template {
      metadata { name = "data" }
      spec {
        access_modes = ["ReadWriteOnce"]
        resources { requests = { storage = "5Gi" } }
      }
    }
  }
}
resource "kubernetes_cron_job_v1" "backup" {
  metadata {
    name      = "backup"
    namespace = local.ns
  }
  spec {
    schedule = "0 2 * * *"
    job_template {
      metadata {}
      spec {
        backoff_limit = 1
        template {
          metadata {}
          spec {
            restart_policy = "Never"
            container {
              name    = "backup"
              image   = "postgres:17-alpine"
              command = ["sh", "-c", "pg_dump \"$DATABASE_URL\" -Fc -f /backup/shop.dump && sha256sum /backup/shop.dump > /backup/shop.sha256"]
              env {
                name = "DATABASE_URL"
                value_from {
                  secret_key_ref {
                    name = kubernetes_secret_v1.db.metadata[0].name
                    key  = "url"
                  }
                }
              }
              volume_mount {
                name       = "backup"
                mount_path = "/backup"
              }
            }
            volume {
              name = "backup"
              host_path { path = "/backup" }
            }
          }
        }
      }
    }
  }
}
resource "kubernetes_deployment_v1" "shop" {
  metadata {
    name      = "shop"
    namespace = local.ns
  }
  wait_for_rollout = true
  timeouts {
    create = "4m"
    update = "90s"
  }
  spec {
    replicas                  = 3
    progress_deadline_seconds = 60
    selector { match_labels = { app = "shop" } }
    strategy {
      type = "RollingUpdate"
      rolling_update {
        max_unavailable = "0"
        max_surge       = "1"
      }
    }
    template {
      metadata { labels = { app = "shop" } }
      spec {
        container {
          name  = "shop"
          image = "shop:${var.release}"
          port { container_port = 8000 }
          env {
            name = "DATABASE_URL"
            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.db.metadata[0].name
                key  = "url"
              }
            }
          }
          readiness_probe {
            http_get {
              path = "/health"
              port = 8000
            }
            period_seconds = 2
          }
          lifecycle {
            pre_stop {
              exec { command = ["sleep", "8"] }
            }
          }
          resources {
            requests = { cpu = "50m", memory = "64Mi" }
            limits   = { memory = "256Mi" }
          }
        }
      }
    }
  }
  depends_on = [kubernetes_stateful_set_v1.db, kubernetes_service_v1.db]
}
resource "kubernetes_service_v1" "shop" {
  metadata {
    name      = "shop"
    namespace = local.ns
  }
  spec {
    type     = "NodePort"
    selector = { app = "shop" }
    port {
      port        = 80
      target_port = 8000
      node_port   = 30080
    }
  }
}
resource "kubernetes_pod_disruption_budget_v1" "shop" {
  metadata {
    name      = "shop"
    namespace = local.ns
  }
  spec {
    min_available = 2
    selector { match_labels = { app = "shop" } }
  }
}
