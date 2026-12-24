# Telugu Pickles on an existing EC2 instance

For a new isolated instance and AWS load balancer address instead, see [`../ec2-isolated/README.md`](../ec2-isolated/README.md).

This is a separate, opt-in deployment from the existing EKS setup. It targets AWS account `224729365656`, region `ap-south-2`, EC2 instance `i-0d091274026a5dda4`, and Route 53 hosted zone `Z092095834M3W9BNONKEN` for `pickles.myshop.com`.

```text
Browser -- HTTPS :443 --> public ALB -- HTTP in VPC :3002 --> EC2 frontend --> gateway --> services --> PostgreSQL
							 |
					   ACM certificate
Route 53 alias ----------------+
```

HTTP on the load balancer redirects to HTTPS. The load balancer has a stable DNS name, so EC2 public-IP changes do not require a DNS-updating Lambda. Terraform does not replace the instance, its existing security groups, or the EKS stack. It attaches an additional security group to the instance's primary network interface. Existing security groups can still expose port 3002: audit them and the subnet/network ACLs before deploying. Only the load balancer should reach port 3002. The database and gateway have no published host ports.

**Important:** this is a demonstration application, not a production-ready shop. Payments are simulated, and the auth service creates a publicly known demo account. Do not use real customer, payment or other sensitive data. HTTPS does not make the application production-ready. Back up the database separately. The public ALB, certificate-related DNS, and other AWS resources may incur charges.

## Prerequisites

1. Confirm the domain is yours, the hosted zone is public and authoritative for it, and that no existing Route 53 record or certificate-validation record will be overwritten. Terraform intentionally does not adopt existing records automatically. Import an existing record into this separate state if appropriate; do not overwrite another application's DNS.
2. In the instance VPC, choose **two public subnets in different availability zones** with routes to an internet gateway and sufficient free IP addresses. These may require separate subnet creation; this configuration does not create them. The instance must be reachable from the ALB on port 3002. Confirm port 3002 is unused, and that this instance has enough disk and memory to build and run the containers without impacting its other application.
3. Set up an encrypted, versioned S3 state bucket in `ap-south-2` with public access blocked. The separate key is `telugu-pickles/ec2-infrastructure.tfstate`. Do not reuse the EKS state key. Terraform uses an S3 lock file and the role needs permissions for both the state object and its `.tflock` object.
4. Install Docker Engine, Docker Compose v2, `curl`, `tar`, and an SSH server on Ubuntu. The `ubuntu` user must be able to run Docker without an interactive sudo prompt. Docker access grants root-equivalent privileges. Ensure the instance's security group and any network ACL allow SSH from GitHub-hosted runners; their IPs change, so use an appropriately controlled runner or access method rather than opening SSH to the world. The instance needs outbound access to package and container registries. It must have a public IP for this SSH workflow.
5. Verify the SSH host key through a trusted channel, for example by checking `sudo ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` on the instance console. Set GitHub's `EC2_SSH_KNOWN_HOSTS` secret to a known_hosts line beginning with the alias `telugu-pickles-ec2`, followed by the **verified** key type and public key. Do not trust an unverified `ssh-keyscan` result.
6. On the EC2 instance create a private env file once. For example, on Ubuntu with OpenSSL installed:

   ```bash
   umask 077
   mkdir -p ~/telugu-pickles-ec2
   test ! -e ~/telugu-pickles-ec2/.env || { echo 'Env file already exists; do not overwrite it'; exit 1; }
   printf 'POSTGRES_PASSWORD=%s\nJWT_SECRET=%s\n' "$(openssl rand -hex 32)" "$(openssl rand -hex 32)" > ~/telugu-pickles-ec2/.env
   ```

   Keep these values private and back them up securely. Do not regenerate the PostgreSQL password in the env file after database initialization without also rotating it in PostgreSQL; changing the environment alone does not change the stored password. Rotating the JWT secret invalidates existing sessions.

## GitHub configuration

Configure repository variables and secrets, or configure the secrets in the `ec2-production` environment. Protect that environment with required reviewers and restrict it to `main` before running either workflow.

| Setting | Type | Value |
|---|---|---|
| `AWS_ROLE_ARN` | Secret | GitHub OIDC role ARN in account `224729365656`; it must allow the required EC2, ALB, ACM, Route 53, S3 and IAM operations. The EC2 deployment only needs `ec2:DescribeInstances`. |
| `EC2_SSH_PRIVATE_KEY` | Secret | Private key for the `ubuntu` account. Never commit it or share it in chat. |
| `EC2_SSH_KNOWN_HOSTS` | Secret | Verified host-key line using the `telugu-pickles-ec2` alias. |
| `EC2_TF_STATE_BUCKET` | Variable | Name of the existing state bucket in `ap-south-2`. |
| `EC2_ALB_SUBNET_IDS` | Variable | JSON list, for example `["subnet-0123456789abcdef0","subnet-0123456789abcdef1"]`. Replace with your two real subnet IDs. |

The OIDC role must trust this repository and its `ec2-production` environment. Existing bootstrap instructions are in `projects/Infrastructure/bootstrap`, but confirm an existing role's permissions, trust and state bucket region before reusing it.

## Deploy

1. Push these files to `main`. Nothing here provisions AWS automatically on push.
2. In GitHub Actions, run **EC2 infrastructure** with `plan`. Review its full plan and cost implications. If the plan proposes modifying resources belonging to another application, stop.
3. Run **EC2 infrastructure** with `apply` and approve the protected environment. The workflow creates a fresh plan at apply time, so inspect it in that run too. ACM DNS validation requires correct public delegation and may take time.
4. Run **Deploy Telugu Pickles to EC2** manually on `main` for the first deployment. Thereafter it runs when **App CI** succeeds for a main-branch push, provided application and CI files have not changed since that tested commit. Both workflows require environment approval when configured. The EC2 workflow checks out the source and builds images on the server; those images are not the ECR images scanned in App CI.
5. Check the workflow's health check and the ALB target health in AWS. When DNS and certificate validation complete, open **https://pickles.myshop.com**. Do not use `:3002` in the public URL.

Alternatively, run **EC2 complete pipeline** on `main`: choose `plan` to run checks and review infrastructure changes, then choose `apply` to rerun checks, create a fresh plan, apply it, and deploy to EC2. An apply run generates and applies a new plan without pausing for a second review; environment approval, if configured, happens before that plan. The checks-only CI run does not publish images or deploy to EKS. The same secrets, variables, prerequisites, and AWS costs above apply.

The deployment uses a dedicated Compose project and volume. It does not publish Prometheus or Grafana; use the existing EKS observability setup separately. It does not delete old release directories, so monitor disk usage. A failed deployment is reported; rollback is not automatic. To roll back, deliberately deploy a known-good release with its Compose file and the same project name and env file; account for database compatibility.

## Troubleshooting

- **AWS authorization fails:** check the OIDC role trust, account, permissions, environment and state bucket region. The workflow refuses a different account.
- **Certificate pending:** check Route 53's public nameserver delegation and validation CNAME. Do not change another application's DNS.
- **SSH fails:** confirm the instance has a public IP, port 22 is reachable from your runner, the SSH username is `ubuntu`, and the verified host-key secret matches the instance.
- **ALB target unhealthy:** check the instance is running, both subnets are public, the attached security group and network ACL allow ALB-to-instance traffic on port 3002, and `curl -f http://127.0.0.1:3002/api/health` succeeds on the instance. Check `docker compose --project-name telugu-pickles-ec2 --env-file ~/telugu-pickles-ec2/.env -f ~/telugu-pickles-ec2/releases/<commit>/docker-compose.ec2.yml ps` and logs.
- **Port already in use:** stop and choose a different port in the Compose file, Terraform security groups and target group together; do not stop the other application.

Destroying Terraform resources removes the ALB, its DNS alias and attached security group; it does not delete the EC2 instance or Compose database volume. Review any destroy plan carefully. No destroy workflow is provided.
