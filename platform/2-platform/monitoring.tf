resource "kubernetes_config_map_v1" "monitoring" {
  metadata {
    name      = "monitoring"
    namespace = local.ns
  }
  data = {
    "prometheus.yml" = <<-Y
      global: {scrape_interval: 10s, evaluation_interval: 10s}
      rule_files: [/etc/monitoring/rules.yml]
      alerting: {alertmanagers: [{static_configs: [{targets: ["localhost:9093"]}]}]}
      scrape_configs: [{job_name: shop, metrics_path: /metrics, static_configs: [{targets: ["shop:80"]}]}]
    Y
    "rules.yml" = <<-Y
      groups:
      - name: shop
        rules:
        - {alert: ShopDown, expr: 'up{job="shop"} == 0', for: 30s}
    Y
    "alertmanager.yml" = <<-Y
      route: {receiver: hook, group_wait: 5s}
      receivers: [{name: hook, webhook_configs: [{url: "http://receiver:8000/"}]}]
    Y
  }
}
resource "kubernetes_deployment_v1" "monitoring" {
  metadata {
    name      = "monitoring"
    namespace = local.ns
  }
  spec {
    selector { match_labels = { app = "monitoring" } }
    template {
      metadata { labels = { app = "monitoring" } }
      spec {
        container {
          name  = "prometheus"
          image = "prom/prometheus:v3.5.0"
          args  = ["--config.file=/etc/monitoring/prometheus.yml"]
          volume_mount {
            name       = "c"
            mount_path = "/etc/monitoring"
          }
        }
        container {
          name  = "alertmanager"
          image = "prom/alertmanager:v0.28.1"
          args  = ["--config.file=/etc/monitoring/alertmanager.yml"]
          volume_mount {
            name       = "c"
            mount_path = "/etc/monitoring"
          }
        }
        volume {
          name = "c"
          config_map { name = kubernetes_config_map_v1.monitoring.metadata[0].name }
        }
      }
    }
  }
}
resource "kubernetes_deployment_v1" "receiver" {
  metadata {
    name      = "receiver"
    namespace = local.ns
  }
  spec {
    selector { match_labels = { app = "receiver" } }
    template {
      metadata { labels = { app = "receiver" } }
      spec {
        container {
          name  = "receiver"
          image = "shop:v1"
          args  = ["receiver"]
        }
      }
    }
  }
}
resource "kubernetes_service_v1" "receiver" {
  metadata {
    name      = "receiver"
    namespace = local.ns
  }
  spec {
    selector = { app = "receiver" }
    port { port = 8000 }
  }
}
