terraform {
  required_version = ">= 1.11"

  # Partial configuration: drill-tf.sh lock init fills in the bucket, key, profile and use_lockfile.
  backend "s3" {}
}

variable "note" {
  type    = string
  default = "v1"
}

# A resource that needs no cloud API: the drill is about the lock, not the resource.
resource "terraform_data" "demo" {
  input = var.note
}
