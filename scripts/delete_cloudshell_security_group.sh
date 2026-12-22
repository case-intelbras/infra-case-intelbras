#!/usr/bin/env bash
set -euo pipefail

region="${1:?AWS region required}"
vpc_id="${2:?VPC ID required}"
group_name="cloudshell-eks-access"

group_id="$(aws ec2 describe-security-groups \
  --region "$region" \
  --filters "Name=vpc-id,Values=$vpc_id" "Name=group-name,Values=$group_name" \
  --query 'SecurityGroups[0].GroupId' \
  --output text)"

if [[ -z "$group_id" || "$group_id" == "None" ]]; then
  echo "No $group_name security group found in $vpc_id; nothing to clean up."
  exit 0
fi

echo "Found temporary CloudShell security group $group_id in $vpc_id."

eni_ids="$(aws ec2 describe-network-interfaces \
  --region "$region" \
  --filters "Name=group-id,Values=$group_id" \
  --query 'NetworkInterfaces[].NetworkInterfaceId' \
  --output text)"

if [[ -n "$eni_ids" && "$eni_ids" != "None" ]]; then
  echo "The CloudShell security group is still attached to network interfaces: $eni_ids" >&2
  echo "Close/delete the CloudShell VPC environment, then rerun the destroy workflow." >&2
  exit 1
fi

security_group_ids="$(aws ec2 describe-security-groups \
  --region "$region" \
  --filters "Name=vpc-id,Values=$vpc_id" \
  --query 'SecurityGroups[].GroupId' \
  --output text)"

for referencing_group_id in $security_group_ids; do
  rules_json="$(aws ec2 describe-security-group-rules \
    --region "$region" \
    --filters "Name=group-id,Values=$referencing_group_id" \
    --output json)"

  while IFS=$'\t' read -r rule_id is_egress; do
    [[ -n "$rule_id" ]] || continue

    if [[ "$is_egress" == "true" ]]; then
      aws ec2 revoke-security-group-egress \
        --region "$region" \
        --group-id "$referencing_group_id" \
        --security-group-rule-ids "$rule_id" >/dev/null
    else
      aws ec2 revoke-security-group-ingress \
        --region "$region" \
        --group-id "$referencing_group_id" \
        --security-group-rule-ids "$rule_id" >/dev/null
    fi
    echo "Removed security group reference rule $rule_id from $referencing_group_id."
  done < <(python3 -c 'import json,sys; target=sys.argv[1]; data=json.load(sys.stdin); [print("%s\t%s" % (r["SecurityGroupRuleId"], str(r.get("IsEgress", False)).lower())) for r in data.get("SecurityGroupRules", []) if r.get("ReferencedGroupInfo", {}).get("GroupId") == target]' "$group_id" <<<"$rules_json")
done

aws ec2 delete-security-group --region "$region" --group-id "$group_id"
echo "Deleted temporary CloudShell security group $group_id."
