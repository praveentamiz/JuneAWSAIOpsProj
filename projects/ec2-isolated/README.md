# Isolated EC2 demonstration deployment

This opt-in stack is separate from the existing EKS and EC2 setups. It creates a new VPC, two public subnets, an internet-facing HTTP application load balancer, a `t3.medium` Ubuntu instance, an instance role for Systems Manager, and an encrypted, versioned private S3 release bucket in account `224729365656`, region `ap-south-2`. It does not change `pickles.myshop.com` or the existing instance. The public ALB, EC2 instance, 50 GiB encrypted volume, public IPv4 address, and other resources incur AWS charges.

**HTTP only:** traffic is not encrypted. This is a demonstration application with simulated payments and a known demo account. Never use real credentials, customer information, or payment data. For production, use a domain you control, TLS, a hardened application, and reviewed access controls.

CloudFormation manages infrastructure state in AWS; a Terraform state bucket is not needed. The new S3 bucket stores release artifacts and is retained on stack deletion. The root EBS volume is also retained when the instance is terminated; retention is not a backup or automatic database recovery. Back up the database and application environment securely. Instance replacement creates a new empty volume and database unless you restore them deliberately.

## Requirements

- Configure `AWS_ROLE_ARN` as an `ec2-production` environment secret. Its GitHub OIDC trust must allow this repository and environment. The role needs permission to use CloudFormation, EC2, ELB, IAM (including creating and passing the new instance role), S3, SSM, and STS in the target account. Scope permissions to this stack and its resources where possible. Do not share credentials or private keys.
- Protect `ec2-production` with required reviewers and restrict it to `main`. The environment approval occurs before the plan or apply job starts.
- Confirm account quotas and that the region offers at least two availability zones. The chosen network CIDR is `10.77.0.0/16`; review it before connecting this VPC to other networks.
- Ensure the previously exposed SSH key is removed from every authorized account and replaced in GitHub; this deployment does not use SSH keys or open port 22.

## Run

1. In GitHub Actions, choose **Isolated EC2 deployment**, branch `main`, action `plan`. Checks run first; then the workflow creates a CloudFormation change set without executing it.
2. Review the change set in AWS CloudFormation, including costs, IAM permissions, resource replacements, and effects on retained data. A plan for a new stack may leave it in `REVIEW_IN_PROGRESS` until a change set is executed.
3. Run the workflow again with action `apply`. It repeats checks and creates and executes a **fresh** change set; it does not apply the previously reviewed plan and does not pause to review the fresh plan. Run only if that behavior is acceptable. Environment approval, if enabled, happens before this new plan.
4. The workflow uploads the release to the private bucket and uses AWS Systems Manager to build and start it on the instance. It waits for the application and load balancer health checks. The workflow summary shows the load balancer URL when successful.

The AMI is selected from Canonical's Ubuntu 24.04 SSM public parameter for the first stack creation and then pinned to the existing stack parameter. Updates can still replace the instance if infrastructure properties change. Do not apply a replacement plan without a tested backup and recovery plan.

The app builds images on the instance; these are not the exact images scanned in App CI. Application passwords are generated on the instance at first boot and kept in `/opt/telugu-pickles/.env`. They are not written to GitHub. Do not regenerate the PostgreSQL password after initialization without rotating it in PostgreSQL. Re-deployment is not an automatic rollback, and old releases and bucket versions consume storage.
