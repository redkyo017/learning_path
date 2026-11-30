# Account B: VPC B (10.61.0.0/16, routable from A) and the overlap VPC
# (10.60.0.0/16, same CIDR as VPC A, so it can never be routed to A).
# Both have an IGW and public subnets so Fargate tasks can pull images
# without NAT. Every resource is count = 0 while enable_account_b is false.

locals {
  b_count         = var.enable_account_b ? 1 : 0
  b_subnet_count  = var.enable_account_b ? 2 : 0
  public_cidrs_b  = ["10.61.0.0/24", "10.61.1.0/24"]
  public_cidrs_ov = ["10.60.0.0/24", "10.60.1.0/24"]
}

resource "aws_vpc" "b" {
  provider             = aws.partner
  count                = local.b_count
  cidr_block           = "10.61.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${var.name_prefix}-b" }
}

resource "aws_internet_gateway" "b" {
  provider = aws.partner
  count    = local.b_count
  vpc_id   = aws_vpc.b[0].id
  tags     = { Name = "${var.name_prefix}-b" }
}

resource "aws_subnet" "b" {
  provider                = aws.partner
  count                   = local.b_subnet_count
  vpc_id                  = aws_vpc.b[0].id
  cidr_block              = local.public_cidrs_b[count.index]
  availability_zone_id    = var.az_ids[count.index]
  map_public_ip_on_launch = true
  tags                    = { Name = "${var.name_prefix}-b-public-${count.index}" }
}

resource "aws_route_table" "b" {
  provider = aws.partner
  count    = local.b_count
  vpc_id   = aws_vpc.b[0].id
  tags     = { Name = "${var.name_prefix}-b-public" }
}

resource "aws_route" "b_default" {
  provider               = aws.partner
  count                  = local.b_count
  route_table_id         = aws_route_table.b[0].id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.b[0].id
}

resource "aws_route_table_association" "b" {
  provider       = aws.partner
  count          = local.b_subnet_count
  subnet_id      = aws_subnet.b[count.index].id
  route_table_id = aws_route_table.b[0].id
}

# --- Overlap VPC (in B) ---------------------------------------------------

resource "aws_vpc" "overlap" {
  provider             = aws.partner
  count                = local.b_count
  cidr_block           = "10.60.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${var.name_prefix}-overlap" }
}

resource "aws_internet_gateway" "overlap" {
  provider = aws.partner
  count    = local.b_count
  vpc_id   = aws_vpc.overlap[0].id
  tags     = { Name = "${var.name_prefix}-overlap" }
}

resource "aws_subnet" "overlap" {
  provider                = aws.partner
  count                   = local.b_subnet_count
  vpc_id                  = aws_vpc.overlap[0].id
  cidr_block              = local.public_cidrs_ov[count.index]
  availability_zone_id    = var.az_ids[count.index]
  map_public_ip_on_launch = true
  tags                    = { Name = "${var.name_prefix}-overlap-public-${count.index}" }
}

resource "aws_route_table" "overlap" {
  provider = aws.partner
  count    = local.b_count
  vpc_id   = aws_vpc.overlap[0].id
  tags     = { Name = "${var.name_prefix}-overlap-public" }
}

resource "aws_route" "overlap_default" {
  provider               = aws.partner
  count                  = local.b_count
  route_table_id         = aws_route_table.overlap[0].id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.overlap[0].id
}

resource "aws_route_table_association" "overlap" {
  provider       = aws.partner
  count          = local.b_subnet_count
  subnet_id      = aws_subnet.overlap[count.index].id
  route_table_id = aws_route_table.overlap[0].id
}
