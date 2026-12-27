terraform {
  required_providers { kind = { source = "tehcyx/kind" } }
}
variable "backup_dir" { type = string }
resource "kind_cluster" "staging" {
  name            = "staging"
  wait_for_ready  = true
  kubeconfig_path = "/tmp/staging.kubeconfig"
  kind_config {
    kind        = "Cluster"
    api_version = "kind.x-k8s.io/v1alpha4"
    node {
      role = "control-plane"
      extra_port_mappings {
        container_port = 30080
        host_port      = 8080
      }
    }
    node {
      role = "worker"
      extra_mounts {
        host_path      = var.backup_dir
        container_path = "/backup"
      }
    }
    node {
      role = "worker"
      extra_mounts {
        host_path      = var.backup_dir
        container_path = "/backup"
      }
    }
  }
}
