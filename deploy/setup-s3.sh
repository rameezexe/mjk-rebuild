#!/usr/bin/env bash
#
# Create the S3 bucket and IAM resources for MJK document storage.
# Run from your laptop with the AWS CLI configured (admin-level access).
#
#   bash deploy/setup-s3.sh
#
# What this does:
#   1. Creates the S3 bucket with Block Public Access ON + AES-256 encryption
#   2. Sets a CORS policy (needed for presigned PUT uploads from mobile apps)
#   3. Creates an IAM policy scoped to this bucket only
#   4. Creates an IAM user with access keys (for the server .env)
#   5. Prints the values to paste into /srv/mjk/api/.env on the server
#
# In production you'd attach the policy to an EC2 instance role instead of
# using long-lived keys. The keys here are a stepping stone that works today.
set -euo pipefail

BUCKET="${S3_BUCKET:-mjk-transport-doc}"
REGION="${AWS_REGION:-ap-south-1}"
IAM_USER="mjk-s3-uploader"
IAM_POLICY_NAME="MJK-S3-Access"
ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"

echo "══════════════════════════════════════════════"
echo "  MJK S3 Setup"
echo "  Bucket : $BUCKET"
echo "  Region : $REGION"
echo "  Account: $ACCOUNT_ID"
echo "══════════════════════════════════════════════"

# ── 1. Create bucket ─────────────────────────────────
if aws s3api head-bucket --bucket "$BUCKET" 2>/dev/null; then
  echo "✓ Bucket $BUCKET already exists"
else
  echo "▶ Creating bucket $BUCKET in $REGION…"
  # ap-south-1 is not us-east-1, so LocationConstraint is required
  aws s3api create-bucket \
    --bucket "$BUCKET" \
    --region "$REGION" \
    --create-bucket-configuration LocationConstraint="$REGION"
  echo "✓ Bucket created"
fi

# ── 2. Block Public Access ───────────────────────────
echo "▶ Enabling Block Public Access…"
aws s3api put-public-access-block \
  --bucket "$BUCKET" \
  --public-access-block-configuration \
    BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

# ── 3. Default encryption (AES-256) ─────────────────
echo "▶ Enabling default encryption (SSE-S3)…"
aws s3api put-bucket-encryption \
  --bucket "$BUCKET" \
  --server-side-encryption-configuration '{
    "Rules": [{"ApplyServerSideEncryptionByDefault": {"SSEAlgorithm": "AES256"}}]
  }'

# ── 4. Versioning (protects against accidental deletes) ─
echo "▶ Enabling versioning…"
aws s3api put-bucket-versioning \
  --bucket "$BUCKET" \
  --versioning-configuration Status=Enabled

# ── 5. CORS (for presigned PUT from mobile/web) ─────
echo "▶ Setting CORS policy…"
aws s3api put-bucket-cors \
  --bucket "$BUCKET" \
  --cors-configuration '{
    "CORSRules": [{
      "AllowedOrigins": ["*"],
      "AllowedMethods": ["GET", "PUT", "POST", "HEAD"],
      "AllowedHeaders": ["*"],
      "MaxAgeSeconds": 3600
    }]
  }'

# ── 6. Lifecycle: abort incomplete multipart uploads ─
echo "▶ Setting lifecycle rule for incomplete uploads…"
aws s3api put-bucket-lifecycle-configuration \
  --bucket "$BUCKET" \
  --lifecycle-configuration '{
    "Rules": [{
      "ID": "AbortIncompleteMultipartUploads",
      "Status": "Enabled",
      "Filter": {},
      "AbortIncompleteMultipartUpload": {"DaysAfterInitiation": 3}
    }]
  }'

# ── 7. IAM policy scoped to this bucket ─────────────
POLICY_ARN="arn:aws:iam::${ACCOUNT_ID}:policy/${IAM_POLICY_NAME}"
POLICY_DOC=$(cat <<POLICY
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "MJKBucketAccess",
      "Effect": "Allow",
      "Action": [
        "s3:PutObject",
        "s3:GetObject",
        "s3:DeleteObject",
        "s3:HeadObject",
        "s3:ListBucket"
      ],
      "Resource": [
        "arn:aws:s3:::${BUCKET}",
        "arn:aws:s3:::${BUCKET}/*"
      ]
    }
  ]
}
POLICY
)

if aws iam get-policy --policy-arn "$POLICY_ARN" 2>/dev/null; then
  echo "✓ IAM policy $IAM_POLICY_NAME already exists"
else
  echo "▶ Creating IAM policy $IAM_POLICY_NAME…"
  aws iam create-policy \
    --policy-name "$IAM_POLICY_NAME" \
    --policy-document "$POLICY_DOC"
  echo "✓ Policy created"
fi

# ── 8. IAM user + access keys ───────────────────────
if aws iam get-user --user-name "$IAM_USER" 2>/dev/null; then
  echo "✓ IAM user $IAM_USER already exists"
  echo ""
  echo "⚠  The user already exists — access keys were shown only once at creation."
  echo "   If you lost them, create new keys manually:"
  echo "     aws iam create-access-key --user-name $IAM_USER"
  echo ""
else
  echo "▶ Creating IAM user $IAM_USER…"
  aws iam create-user --user-name "$IAM_USER"

  echo "▶ Attaching policy…"
  aws iam attach-user-policy \
    --user-name "$IAM_USER" \
    --policy-arn "$POLICY_ARN"

  echo "▶ Creating access keys…"
  KEYS=$(aws iam create-access-key --user-name "$IAM_USER" --output json)
  ACCESS_KEY=$(echo "$KEYS" | grep -o '"AccessKeyId": *"[^"]*"' | cut -d'"' -f4)
  SECRET_KEY=$(echo "$KEYS" | grep -o '"SecretAccessKey": *"[^"]*"' | cut -d'"' -f4)

  echo ""
  echo "══════════════════════════════════════════════"
  echo "  ✅  S3 + IAM setup complete!"
  echo ""
  echo "  Add these to /srv/mjk/api/.env on the server:"
  echo ""
  echo "  STORAGE_DRIVER=s3"
  echo "  AWS_REGION=$REGION"
  echo "  S3_BUCKET=$BUCKET"
  echo "  AWS_ACCESS_KEY_ID=$ACCESS_KEY"
  echo "  AWS_SECRET_ACCESS_KEY=$SECRET_KEY"
  echo ""
  echo "  ⚠  Save these credentials now — the secret key"
  echo "     cannot be retrieved again."
  echo "══════════════════════════════════════════════"
fi
