#!/usr/bin/env bash
set -euo pipefail

# Idempotent setup for GitHub Actions OIDC -> AWS IAM role + explicit-deny guardrails.
# Usage:
#   AWS_PROFILE=ese-sandbox TS_CREATOR="you@company.com" TS_TEAM="platform" ./aws-setup/setup_aws_oidc_role.sh

AWS_PROFILE="${AWS_PROFILE:-ese-sandbox}"
GITHUB_REPO="${GITHUB_REPO:-jon94/terraform-aws-ci-demo}"
GITHUB_BRANCH_REF="${GITHUB_BRANCH_REF:-refs/heads/main}"
GITHUB_REPO_IMMUTABLE_SUB="${GITHUB_REPO_IMMUTABLE_SUB:-repo:jon94@40360784/terraform-aws-ci-demo@1483144255:ref:refs/heads/main}"
ROLE_NAME="${ROLE_NAME:-GitHubActions-Terraform-Demo-Role}"
OIDC_URL="https://token.actions.githubusercontent.com"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
POLICIES_DIR="${SCRIPT_DIR}/policies"

export AWS_PROFILE
export AWS_PAGER=""

TAG_ARGS=()
if [[ -n "${TS_CREATOR:-}" ]]; then
  TAG_ARGS+=("Key=ts_creator,Value=${TS_CREATOR}")
fi
if [[ -n "${TS_TEAM:-}" ]]; then
  TAG_ARGS+=("Key=ts_team,Value=${TS_TEAM}")
fi

ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
echo "Authenticated to AWS account: ${ACCOUNT_ID} (profile: ${AWS_PROFILE})"

OIDC_ARN="arn:aws:iam::${ACCOUNT_ID}:oidc-provider/token.actions.githubusercontent.com"
if aws iam get-open-id-connect-provider --open-id-connect-provider-arn "${OIDC_ARN}" >/dev/null 2>&1; then
  echo "OIDC provider already exists: ${OIDC_ARN}"
else
  echo "Creating GitHub Actions OIDC provider..."
  aws iam create-open-id-connect-provider \
    --url "${OIDC_URL}" \
    --client-id-list "sts.amazonaws.com" \
    --thumbprint-list "6938fd4d98bab03faadb97b34396831e3780aea1" "1c58a3a8518e8759bf075b76b750d4f2df264fcd" >/dev/null
  if [[ ${#TAG_ARGS[@]} -gt 0 ]]; then
    aws iam tag-open-id-connect-provider --open-id-connect-provider-arn "${OIDC_ARN}" --tags "${TAG_ARGS[@]}" >/dev/null
  fi
  echo "Created OIDC provider: ${OIDC_ARN}"
fi

TRUST_DOC="$(mktemp)"
ALLOW_DOC="$(mktemp)"
trap 'rm -f "${TRUST_DOC}" "${ALLOW_DOC}"' EXIT

cat << JSON > "${TRUST_DOC}"
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "GitHubActionsOIDCTrustMainOnly",
      "Effect": "Allow",
      "Principal": {
        "Federated": "${OIDC_ARN}"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
          "token.actions.githubusercontent.com:sub": [
            "repo:${GITHUB_REPO}:ref:${GITHUB_BRANCH_REF}",
            "${GITHUB_REPO_IMMUTABLE_SUB}"
          ]
        }
      }
    }
  ]
}
JSON

if aws iam get-role --role-name "${ROLE_NAME}" >/dev/null 2>&1; then
  echo "Role already exists, updating trust policy: ${ROLE_NAME}"
  aws iam update-assume-role-policy \
    --role-name "${ROLE_NAME}" \
    --policy-document "file://${TRUST_DOC}" >/dev/null
else
  echo "Creating IAM role: ${ROLE_NAME}"
  aws iam create-role \
    --role-name "${ROLE_NAME}" \
    --assume-role-policy-document "file://${TRUST_DOC}" \
    --description "Scoped GitHub Actions OIDC role for Terraform EC2 policy-denial correlation demo" >/dev/null
fi

if [[ ${#TAG_ARGS[@]} -gt 0 ]]; then
  echo "Applying compliance tags to ${ROLE_NAME}..."
  aws iam tag-role --role-name "${ROLE_NAME}" --tags "${TAG_ARGS[@]}" >/dev/null
fi

cat << JSON > "${ALLOW_DOC}"
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "TerraformEC2ReadOnly",
      "Effect": "Allow",
      "Action": [
        "ec2:DescribeImages",
        "ec2:DescribeVpcs",
        "ec2:DescribeSubnets",
        "ec2:DescribeInstances",
        "ec2:DescribeInstanceTypes",
        "ec2:DescribeInstanceAttribute",
        "ec2:DescribeInstanceCreditSpecifications",
        "ec2:DescribeVolumes",
        "ec2:DescribeSecurityGroups",
        "ec2:DescribeNetworkInterfaces",
        "ec2:DescribeTags",
        "sts:GetCallerIdentity"
      ],
      "Resource": "*"
    },
    {
      "Sid": "TerraformEC2Launch",
      "Effect": "Allow",
      "Action": [
        "ec2:RunInstances"
      ],
      "Resource": "*"
    },
    {
      "Sid": "TerraformEC2CreateTagsOnLaunch",
      "Effect": "Allow",
      "Action": [
        "ec2:CreateTags"
      ],
      "Resource": "*",
      "Condition": {
        "StringEquals": {
          "ec2:CreateAction": "RunInstances"
        }
      }
    },
    {
      "Sid": "CloudFormationScopedDemoStacks",
      "Effect": "Allow",
      "Action": [
        "cloudformation:CreateStack",
        "cloudformation:DeleteStack",
        "cloudformation:DescribeStacks",
        "cloudformation:DescribeStackEvents"
      ],
      "Resource": "arn:aws:cloudformation:*:${ACCOUNT_ID}:stack/demo-cfn-vm-*/*"
    },
    {
      "Sid": "CloudFormationValidateTemplate",
      "Effect": "Allow",
      "Action": [
        "cloudformation:ValidateTemplate"
      ],
      "Resource": "*"
    },
    {
      "Sid": "TerraformEC2ScopedMutations",
      "Effect": "Allow",
      "Action": [
        "ec2:TerminateInstances",
        "ec2:DeleteTags",
        "ec2:ModifyInstanceMetadataOptions",
        "ec2:StopInstances"
      ],
      "Resource": "*",
      "Condition": {
        "StringEquals": {
          "aws:ResourceTag/Repository": "${GITHUB_REPO}"
        }
      }
    }
  ]
}
JSON

echo "Putting scoped allow policy on ${ROLE_NAME}..."
aws iam put-role-policy \
  --role-name "${ROLE_NAME}" \
  --policy-name "TerraformDemo-EC2Allow" \
  --policy-document "file://${ALLOW_DOC}" >/dev/null

echo "Attaching explicit-deny guardrail policies on ${ROLE_NAME}..."
aws iam put-role-policy \
  --role-name "${ROLE_NAME}" \
  --policy-name "TerraformDemo-DenyUnapprovedInstanceTypes" \
  --policy-document "file://${POLICIES_DIR}/deny-unapproved-instance-types.json" >/dev/null

aws iam put-role-policy \
  --role-name "${ROLE_NAME}" \
  --policy-name "TerraformDemo-DenyNonApacRegions" \
  --policy-document "file://${POLICIES_DIR}/deny-non-apac-regions.json" >/dev/null

aws iam put-role-policy \
  --role-name "${ROLE_NAME}" \
  --policy-name "TerraformDemo-RequireEbsEncryption" \
  --policy-document "file://${POLICIES_DIR}/require-ebs-encryption.json" >/dev/null

ROLE_ARN="$(aws iam get-role --role-name "${ROLE_NAME}" --query 'Role.Arn' --output text)"
echo ""
echo "Setup complete."
echo "AWS_TERRAFORM_ROLE_ARN=${ROLE_ARN}"
