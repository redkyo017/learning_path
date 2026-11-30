# Contract outputs. Null when nothing is on (consumers read with try()).
# connection_type: peering | tgw | privatelink | lattice
# connection_id:   peering connection | transit gateway | the A -> B interface
#                  endpoint | the Lattice resource configuration
# a_to_b_url / b_to_a_url: the friendly name a client in the source VPC calls.

locals {
  conn_type = (
    local.peering ? "peering" :
    local.tgw ? "tgw" :
    local.privlink ? "privatelink" :
    local.lattice_r ? "lattice" :
    null
  )

  conn_id = (
    local.peering ? one(aws_vpc_peering_connection.this[*].id) :
    local.tgw ? local.tgw_id :
    local.privlink ? one(aws_vpc_endpoint.partner[*].id) :
    local.lattice_r ? one(aws_vpclattice_resource_configuration.overlap[*].id) :
    null
  )

  url_a_to_b = (
    local.routed || local.privlink ? "http://partner.${local.zone_name}" :
    local.lattice_r ? "http://overlap.${local.zone_name}" :
    null
  )

  url_b_to_a = (
    local.routed || local.privlink ? "http://team.${local.zone_name}" :
    null
  )
}

output "connection_type" { value = local.conn_type }
output "connection_id" { value = local.conn_id }
output "a_to_b_url" { value = local.url_a_to_b }
output "b_to_a_url" { value = local.url_b_to_a }
