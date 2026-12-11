terraform {
  backend "s3" {
    bucket       = "aws-infra-stage-tfstate-552595042236"
    key          = "terraform.tfstate"
    region       = "eu-west-3"
    use_lockfile = true

  }
}
