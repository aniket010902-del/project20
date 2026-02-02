################################### DATA ###############################################



data "aws_availability_zones" "available" {}



# REVERTED: Back to Amazon Linux 2 as requested

data "aws_ami" "aws_linux2_x86" {

  most_recent = true

  owners      = ["amazon"]



  filter {

    name   = "name"

    values = ["amzn2-ami-hvm-*-x86_64-gp2"]

  }



  filter {

    name   = "root-device-type"

    values = ["ebs"]

  }



  filter {

    name   = "virtualization-type"

    values = ["hvm"]

  }



  filter {

    name   = "architecture"

    values = ["x86_64"]

  }

}



################################### NETWORKING #########################################



resource "aws_vpc" "vpc" {

  cidr_block           = var.network_address_space

  enable_dns_support   = true

  enable_dns_hostnames = true



  tags = {

    Name = "tf-web-vpc"

  }

}



resource "aws_internet_gateway" "igw" {

  vpc_id = aws_vpc.vpc.id



  tags = {

    Name = "tf-web-igw"

  }

}



resource "aws_subnet" "subnet" {

  count                   = var.subnet_count

  vpc_id                  = aws_vpc.vpc.id

  cidr_block              = cidrsubnet(var.network_address_space, 8, count.index)

  map_public_ip_on_launch = true

  availability_zone       = data.aws_availability_zones.available.names[count.index]



  tags = {

    Name = "tf-web-subnet-${count.index}"

  }

}



resource "aws_route_table" "rtb" {

  vpc_id = aws_vpc.vpc.id



  route {

    cidr_block = "0.0.0.0/0"

    gateway_id = aws_internet_gateway.igw.id

  }



  tags = {

    Name = "tf-web-public-rt"

  }

}



resource "aws_route_table_association" "rta-subnet" {

  count          = var.subnet_count

  subnet_id      = aws_subnet.subnet[count.index].id

  route_table_id = aws_route_table.rtb.id

}



################################### SECURITY GROUPS #####################################



# 1. NEW: Security Group for the Load Balancer (Open to World)

resource "aws_security_group" "lb_sg" {

  name        = "tf-lb-sg"

  description = "Allow HTTP to Load Balancer"

  vpc_id      = aws_vpc.vpc.id



  ingress {

    description = "HTTP from internet"

    from_port   = 80

    to_port     = 80

    protocol    = "tcp"

    cidr_blocks = ["0.0.0.0/0"]

  }



  egress {

    from_port   = 0

    to_port     = 0

    protocol    = "-1"

    cidr_blocks = ["0.0.0.0/0"]

  }



  tags = {

    Name = "tf-lb-sg"

  }

}



# 2. UPDATED: Instance SG (Only allow traffic from Load Balancer & SSH)

resource "aws_security_group" "web_sg" {

  name        = "web-sg"

  description = "Allow SSH from your IP and HTTP from Load Balancer"

  vpc_id      = aws_vpc.vpc.id



  # SSH - restrict to your IP (unchanged)

  ingress {

    description = "SSH from your IP"

    from_port   = 22

    to_port     = 22

    protocol    = "tcp"

    cidr_blocks = ["223.186.153.90/32"] 

  }



  # HTTP - CHANGED: Allow ONLY from the Load Balancer SG

  ingress {

    description     = "HTTP from Load Balancer"

    from_port       = 80

    to_port         = 80

    protocol        = "tcp"

    security_groups = [aws_security_group.lb_sg.id]

  }



  egress {

    description = "Allow all outbound"

    from_port   = 0

    to_port     = 0

    protocol    = "-1"

    cidr_blocks = ["0.0.0.0/0"]

  }



  tags = {

    Name = "web-sg"

  }

}



################################### LOAD BALANCER ######################################



# 3. NEW: Create the Application Load Balancer

resource "aws_lb" "app_lb" {

  name               = "tf-web-alb"

  internal           = false

  load_balancer_type = "application"

  security_groups    = [aws_security_group.lb_sg.id]

  subnets            = aws_subnet.subnet[*].id



  tags = {

    Name = "tf-web-alb"

  }

}



# 4. NEW: Create Target Group

resource "aws_lb_target_group" "app_tg" {

  name     = "tf-web-tg"

  port     = 80

  protocol = "HTTP"

  vpc_id   = aws_vpc.vpc.id



  health_check {

    path                = "/"

    matcher             = "200"

    interval            = 10

    timeout             = 5

    healthy_threshold   = 2

    unhealthy_threshold = 2

  }

}



# 5. NEW: Create Listener (Forwards traffic from LB to Target Group)

resource "aws_lb_listener" "app_listener" {

  load_balancer_arn = aws_lb.app_lb.arn

  port              = "80"

  protocol          = "HTTP"



  default_action {

    type             = "forward"

    target_group_arn = aws_lb_target_group.app_tg.arn

  }

}



# 6. NEW: Attach Instances to Target Group

resource "aws_lb_target_group_attachment" "app_tg_attach" {

  count            = var.instance_count

  target_group_arn = aws_lb_target_group.app_tg.arn

  target_id        = aws_instance.myinstance[count.index].id

  port             = 80

}



################################### COMPUTE ############################################



resource "aws_instance" "myinstance" {

  count                  = var.instance_count

  ami                    = data.aws_ami.aws_linux2_x86.id # REVERTED: Uses Amazon Linux 2

  instance_type          = "t2.micro"

  subnet_id              = aws_subnet.subnet[count.index % var.subnet_count].id

  vpc_security_group_ids = [aws_security_group.web_sg.id]

  key_name               = var.key_name



  root_block_device {

    encrypted   = true

    volume_size = 8

  }



  # REVERTED: Original 'yum' User Data script

  user_data = <<-EOF

    #!/bin/bash

    set -eux

    yum update -y

    amazon-linux-extras enable nginx1

    yum install -y nginx

    systemctl enable nginx



    cat >/usr/share/nginx/html/index.html <<'EOPAGE'

    <!doctype html>

    <html>

      <head>

        <meta charset="utf-8"/>

        <title>Terraform NGINX Web Server</title>

        <style>

          body { font-family: Arial, sans-serif; margin: 40px; }

          h1 { color: #2f855a; }

          code { background: #f7fafc; padding: 2px 6px; border-radius: 4px; }

        </style>

      </head>

      <body>

        <h1>It works! </h1>

        <p>Deployed via Terraform on $${HOSTNAME} (Amazon Linux 2)</p>

      </body>

    </html>

    EOPAGE



    systemctl start nginx

  EOF



  tags = {

    Name      = "Terraform-${count.index + 1}"

    Role      = "web"

    ManagedBy = "terraform"

  }

}



################################### OUTPUTS ############################################



# 7. UPDATED: Output the Load Balancer DNS Name (This is the URL you visit)

output "load_balancer_dns" {

  description = "The DNS name of the load balancer"

  value       = "http://${aws_lb.app_lb.dns_name}"

}



output "web_instance_ips" {

  description = "Public IPs of backend instances (for debugging)"

  value       = aws_instance.myinstance[*].public_ip

}
