# Account A: 2 public + 2 private subnets. No NAT gateway anywhere.
# Private subnets hold only internal ALB/NLB/endpoint ENIs, so their route
# tables have no default route (only the implicit local route).

locals {
  public_cidrs_a  = ["10.60.0.0/24", "10.60.1.0/24"]
  private_cidrs_a = ["10.60.10.0/24", "10.60.11.0/24"]
}

resource "aws_vpc" "a" {
  cidr_block           = "10.60.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${var.name_prefix}-a" }
}

resource "aws_internet_gateway" "a" {
  vpc_id = aws_vpc.a.id
  tags   = { Name = "${var.name_prefix}-a" }
}

resource "aws_subnet" "public_a" {
  count                   = 2
  vpc_id                  = aws_vpc.a.id
  cidr_block              = local.public_cidrs_a[count.index]
  availability_zone_id    = var.az_ids[count.index]
  map_public_ip_on_launch = true
  tags                    = { Name = "${var.name_prefix}-a-public-${count.index}" }
}

resource "aws_subnet" "private_a" {
  count                = 2
  vpc_id               = aws_vpc.a.id
  cidr_block           = local.private_cidrs_a[count.index]
  availability_zone_id = var.az_ids[count.index]
  tags                 = { Name = "${var.name_prefix}-a-private-${count.index}" }
}

resource "aws_route_table" "public_a" {
  vpc_id = aws_vpc.a.id
  tags   = { Name = "${var.name_prefix}-a-public" }
}

resource "aws_route" "public_a_default" {
  route_table_id         = aws_route_table.public_a.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.a.id
}

resource "aws_route_table_association" "public_a" {
  count          = 2
  subnet_id      = aws_subnet.public_a[count.index].id
  route_table_id = aws_route_table.public_a.id
}

# One table per private subnet so later layers can add routes (peering, TGW)
# per AZ. Deliberately no aws_route with 0.0.0.0/0.
resource "aws_route_table" "private_a" {
  count  = 2
  vpc_id = aws_vpc.a.id
  tags   = { Name = "${var.name_prefix}-a-private-${count.index}" }
}

resource "aws_route_table_association" "private_a" {
  count          = 2
  subnet_id      = aws_subnet.private_a[count.index].id
  route_table_id = aws_route_table.private_a[count.index].id
}
