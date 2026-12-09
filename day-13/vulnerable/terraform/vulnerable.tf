# vulnerable.tf
resource "aws_s3_bucket" "data" {
  bucket = "my-data-bucket"

  # No encryption!
  # No versioning!
  # No access logging!
}

resource "aws_security_group" "web" {
  name = "web-sg"

  ingress {
    from_port   = 0
    to_port     = 65535
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]  # Open to world!
  }
}

resource "aws_db_instance" "main" {
  engine         = "postgres"
  instance_class = "db.t3.micro"

  # Publicly accessible!
  publicly_accessible = true

  # No encryption
  storage_encrypted = false

  # Hardcoded password
  password = "password123"
}
