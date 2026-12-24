terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0, < 7.0"
    }
  }
}

# --------------------------------------------------
# Provider
# --------------------------------------------------

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "docker-swarm-lab"
      Environment = "dev"
      ManagedBy   = "Terraform"
    }
  }
}

# --------------------------------------------------
# Variables
# --------------------------------------------------

variable "aws_region" {
  description = "AWS deployment region"
  type        = string
  default     = "ap-south-1"
}

variable "instance_type" {
  description = "EC2 instance type"
  type        = string
  default     = "t3.small"
}

variable "root_volume_size" {
  description = "EC2 root EBS volume size in GB"
  type        = number
  default     = 10
}

variable "key_name" {
  description = "Existing AWS EC2 Key Pair name for SSH access"
  type        = string
  default     = "saiful-rasel" # <-- আপনার AWS Key Pair-এর নাম এখানে দিন
}

# --------------------------------------------------
# Availability Zones
# --------------------------------------------------

data "aws_availability_zones" "available" {
  state = "available"
}

# --------------------------------------------------
# Ubuntu 24.04 LTS AMI
# --------------------------------------------------

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd*/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# --------------------------------------------------
# VPC
# --------------------------------------------------

resource "aws_vpc" "swarm" {
  cidr_block           = "10.20.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "docker-swarm-vpc"
  }
}

# --------------------------------------------------
# Internet Gateway
# --------------------------------------------------

resource "aws_internet_gateway" "swarm" {
  vpc_id = aws_vpc.swarm.id

  tags = {
    Name = "docker-swarm-igw"
  }
}

# --------------------------------------------------
# Public Subnet
# --------------------------------------------------

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.swarm.id
  cidr_block              = "10.20.0.0/24"
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true

  tags = {
    Name = "docker-swarm-public-subnet"
  }
}

# --------------------------------------------------
# Public Route Table
# --------------------------------------------------

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.swarm.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.swarm.id
  }

  tags = {
    Name = "docker-swarm-public-rt"
  }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

# --------------------------------------------------
# Security Group
# --------------------------------------------------

resource "aws_security_group" "swarm" {
  name        = "docker-swarm-sg"
  description = "Docker Swarm node communication and SSH"
  vpc_id      = aws_vpc.swarm.id

  # SSH Access (Port 22)
  ingress {
    description = "SSH access"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"] # নিরাপত্তার জন্য চাইলে এখানে আপনার নিজের IP/32 দিতে পারেন
  }

  # Manager control-plane communication.
  ingress {
    description = "Swarm management"
    from_port   = 2377
    to_port     = 2377
    protocol    = "tcp"
    self        = true
  }

  # Node discovery and communication.
  ingress {
    description = "Swarm node communication TCP"
    from_port   = 7946
    to_port     = 7946
    protocol    = "tcp"
    self        = true
  }

  ingress {
    description = "Swarm node communication UDP"
    from_port   = 7946
    to_port     = 7946
    protocol    = "udp"
    self        = true
  }

  # Overlay network VXLAN traffic.
  ingress {
    description = "Swarm overlay VXLAN"
    from_port   = 4789
    to_port     = 4789
    protocol    = "udp"
    self        = true
  }

  # Outbound internet access.
  egress {
    description = "Allow outbound traffic"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "docker-swarm-sg"
  }
}

# --------------------------------------------------
# EC2 Instances
# --------------------------------------------------

locals {
  swarm_nodes = {
    manager = {
      role = "manager"
    }
    worker_1 = {
      role = "worker"
    }
    worker_2 = {
      role = "worker"
    }
  }
}

resource "aws_instance" "nodes" {
  for_each = local.swarm_nodes

  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.swarm.id]
  key_name               = var.key_name

  # Assign Public IP to all nodes
  associate_public_ip_address = true

  # Require IMDSv2.
  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }

  root_block_device {
    volume_size           = var.root_volume_size
    volume_type           = "gp3"
    encrypted             = true
    delete_on_termination = true
  }

  tags = {
    Name = "docker-swarm-${replace(each.key, "_", "-")}"
    Role = each.value.role
  }
}

# --------------------------------------------------
# Outputs
# --------------------------------------------------

output "vpc_id" {
  value = aws_vpc.swarm.id
}

output "public_subnet_id" {
  value = aws_subnet.public.id
}

output "node_details" {
  description = "Docker Swarm EC2 instance details"

  value = {
    for name, instance in aws_instance.nodes :
    name => {
      instance_id = instance.id
      public_ip   = instance.public_ip
      private_ip  = instance.private_ip
    }
  }
}

output "ssh_commands" {
  description = "Connect to each node using SSH"

  value = {
    for name, instance in aws_instance.nodes :
    name => "ssh -i ~/.ssh/${var.key_name}.pem ubuntu@${instance.public_ip}"
  }
}
