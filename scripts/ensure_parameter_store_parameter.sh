#!/usr/bin/env bash
set -euo pipefail

region="${1:?AWS region required}"
parameter_name="${2:?SSM parameter name required}"
error_file="$(mktemp)"
trap 'rm -f "$error_file"' EXIT

# Read only the name so an existing secret value is never printed or captured.
if aws ssm get-parameter --region "$region" --name "$parameter_name" \
  --query 'Parameter.Name' --output text 2>"$error_file"; then
  echo "SecureString parameter already exists: $parameter_name (value preserved)."
  exit 0
fi

if ! grep -q 'ParameterNotFound' "$error_file"; then
  cat "$error_file" >&2
  exit 1
fi

aws ssm put-parameter \
  --region "$region" \
  --name "$parameter_name" \
  --type SecureString \
  --value 'PENDING_MANUAL_SECRET' \
  --description 'Replace the placeholder with the Intelbras API token using a secure channel.' \
  --no-overwrite >/dev/null
echo "Created SecureString parameter: $parameter_name. Replace its placeholder value securely."
