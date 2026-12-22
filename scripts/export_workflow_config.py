#!/usr/bin/env python3
"""Expose validated non-secret values as GitHub Actions job outputs."""

from pathlib import Path
import os
import yaml

config = yaml.safe_load(Path("controlroom.yaml").read_text(encoding="utf-8"))
values = {
    "project": config["project"],
    "environment": config["environment"],
    "account_id": config["aws"]["account_id"],
    "region": config["aws"]["region"],
    "plan_role_arn": f"arn:aws:iam::{config['aws']['account_id']}:role/{config['iam']['plan_role_name']}",
    "apply_role_arn": f"arn:aws:iam::{config['aws']['account_id']}:role/{config['iam']['apply_role_name']}",
    "endpoint_role_arn": f"arn:aws:iam::{config['aws']['account_id']}:role/{config['iam']['endpoint_role_name']}",
    "destroy": str(config["destroy"]).lower(),
    "state_bucket": config["terraform"]["backend"]["bucket_name"],
    "platform_key": config["terraform"]["state_keys"]["platform"],
    "addons_key": config["terraform"]["state_keys"]["addons"],
    "persistent_key": config["terraform"]["state_keys"]["persistent"],
    "cluster_name": config["naming"]["cluster_name"],
    "runner_label": config["github"]["runner_label"],
    "desired_nodes": config["eks"]["node_group"]["desired_size"],
    "ecr_repository": config["naming"]["ecr_repository"],
    "ecr_enabled": str(config["components"]["ecr"]).lower(),
    "alb_controller_enabled": str(config["components"]["alb_controller"]).lower(),
    "metrics_server_enabled": str(config["components"]["metrics_server"]).lower(),
    "argocd_enabled": str(config["components"]["argocd"]).lower(),
    "prometheus_enabled": str(config["components"]["prometheus"]).lower(),
    "parameter_store_enabled": str(config["security"]["parameter_store"]).lower(),
    "parameter_path": config["security"]["parameter_path"],
    "gitops_enabled": str(config["application"]["gitops_enabled"]).lower(),
    "cloudwatch_alerts_enabled": str(config["observability"]["cloudwatch_alerts_enabled"]).lower(),
    "alert_email": config["observability"]["alert_email"],
    "application_namespace": config["application"]["namespace"],
}
with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
    for key, value in values.items():
        output.write(f"{key}={value}\n")
