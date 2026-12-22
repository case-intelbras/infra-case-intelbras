#!/usr/bin/env python3
"""Confirm tagged-resource candidates against the owning AWS service API."""
import json
import subprocess
import sys


def aws_json(args):
    result = subprocess.run(["aws", *args, "--output", "json"], text=True, capture_output=True)
    if result.returncode:
        message = result.stderr.strip()
        # These errors mean the candidate has already been removed. Permission and
        # all other errors remain fatal so the pipeline cannot report a false pass.
        if any(code in message for code in ("InvalidInstanceID.NotFound", "InvalidVolume.NotFound", "InvalidNetworkInterfaceID.NotFound", "InvalidGroup.NotFound", "NatGatewayNotFound", "NotFoundException", "NotFound")):
            return None
        raise RuntimeError(message or f"AWS CLI failed: {' '.join(args)}")
    return json.loads(result.stdout or "null")


def confirmed_active(arn, region):
    if ":repository/" in arn or ":bucket/" in arn or arn.startswith("arn:") and ":s3:::" in arn:
        return False  # Persistent ECR and Terraform state bucket.
    resource = arn.split(":", 5)[-1]
    if ":instance/" in arn:
        ident = resource.rsplit("/", 1)[-1]
        data = aws_json(["ec2", "describe-instances", "--region", region, "--instance-ids", ident])
        return any(i["State"]["Name"] != "terminated" for r in (data or {}).get("Reservations", []) for i in r.get("Instances", []))
    if ":natgateway/" in arn:
        data = aws_json(["ec2", "describe-nat-gateways", "--region", region, "--nat-gateway-ids", resource.rsplit("/", 1)[-1]])
        return any(n["State"] not in ("deleted", "failed") for n in (data or {}).get("NatGateways", []))
    if ":volume/" in arn:
        data = aws_json(["ec2", "describe-volumes", "--region", region, "--volume-ids", resource.rsplit("/", 1)[-1]])
        return bool((data or {}).get("Volumes"))
    if ":network-interface/" in arn:
        data = aws_json(["ec2", "describe-network-interfaces", "--region", region, "--network-interface-ids", resource.rsplit("/", 1)[-1]])
        return bool((data or {}).get("NetworkInterfaces"))
    if ":security-group/" in arn:
        data = aws_json(["ec2", "describe-security-groups", "--region", region, "--group-ids", resource.rsplit("/", 1)[-1]])
        return bool((data or {}).get("SecurityGroups"))
    if ":key/" in arn:
        data = aws_json(["kms", "describe-key", "--region", region, "--key-id", resource.rsplit("/", 1)[-1]])
        return bool(data and data.get("KeyMetadata", {}).get("KeyState") != "PendingDeletion")
    if ":podidentityassociation/" in arn:
        association_path = resource.removeprefix("podidentityassociation/")
        cluster_name, association_id = association_path.split("/", 1)
        data = aws_json([
            "eks", "describe-pod-identity-association", "--region", region,
            "--cluster-name", cluster_name, "--association-id", association_id,
        ])
        return bool(data and data.get("association"))
    if arn.split(":", 5)[2] == "sns":
        data = aws_json(["sns", "get-topic-attributes", "--region", region, "--topic-arn", arn])
        return data is not None
    # Unknown resource types remain candidates: absence cannot be asserted safely.
    return True


def main():
    region = sys.argv[1]
    arns = json.load(sys.stdin)
    active = []
    for arn in arns:
        if confirmed_active(arn, region):
            active.append(arn)
    print("\n".join(active))


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, ValueError, KeyError) as exc:
        print(f"Resource verification failed: {exc}", file=sys.stderr)
        sys.exit(2)
